// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics
import IOKit
import AppKit
import Combine
import LeanDomain
import LeanPlatform

// MARK: - Display Model

public struct DisplayInfo: Identifiable, Equatable, Sendable {
    public let id: CGDirectDisplayID
    public var name: String
    public let isBuiltIn: Bool
    public var brightness: Double   // 0.0 ... 1.0
    public var isConnected: Bool   // true = active in WindowServer, false = online but asleep or mirroring another display
    public var resolution: String
    public var externalIndex: Int?
    public var isVirtual: Bool = false

    public static func == (lhs: DisplayInfo, rhs: DisplayInfo) -> Bool {
        lhs.id == rhs.id &&
        abs(lhs.brightness - rhs.brightness) < 0.001 &&
        lhs.isConnected == rhs.isConnected &&
        lhs.name == rhs.name &&
        lhs.resolution == rhs.resolution &&
        lhs.isVirtual == rhs.isVirtual
    }
}

// MARK: - Private DisplayServices Function Signatures (Apple Silicon Native)

private typealias GetBrightnessFunc = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias SetBrightnessFunc = @convention(c) (CGDirectDisplayID, Float) -> Int32

// MARK: - Display Manager

@MainActor
public class DisplayManager: ObservableObject {
    public static let shared = DisplayManager()

    @Published public var monitors: [DisplayInfo] = []
    @Published public var selectedID: CGDirectDisplayID? = nil
    @Published public var isCursorBased: Bool = true {
        didSet {
            UserDefaults.standard.set(isCursorBased, forKey: "cursor_based_brightness")
            KeyboardInteractionState.shared.cursorBrightnessEnabled = isCursorBased
        }
    }
    @Published public var isRefreshing: Bool = false
    @Published public var hasAccessibility: Bool = false
    @Published public var alertMessage: String? = nil
    @Published public var showAlert: Bool = false

    private var brightnessCache: [CGDirectDisplayID: Double] = [:]
    private var cachedDisplayNames: [CGDirectDisplayID: String] = [:]
    private var cachedDisplayResolutions: [CGDirectDisplayID: String] = [:]
    private var dsGetBrightness: GetBrightnessFunc?
    private var dsSetBrightness: SetBrightnessFunc?
    private var permCheckTimer: Timer?
    private var accessibilityObserver: NSObjectProtocol?

    private init() {
        appLog("🚀 DisplayManager: Initializing...")
        // Load DisplayServices for Apple Silicon Built-in display brightness
        if let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW) {
            if let symGet = dlsym(handle, "DisplayServicesGetBrightness") {
                self.dsGetBrightness = unsafeBitCast(symGet, to: GetBrightnessFunc.self)
            }
            if let symSet = dlsym(handle, "DisplayServicesSetBrightness") {
                self.dsSetBrightness = unsafeBitCast(symSet, to: SetBrightnessFunc.self)
            }
        }

        if let savedCursor = UserDefaults.standard.object(forKey: "cursor_based_brightness") as? Bool {
            self.isCursorBased = savedCursor
        } else {
            self.isCursorBased = true
        }
        KeyboardInteractionState.shared.cursorBrightnessEnabled = self.isCursorBased

        refreshDisplays()

        if let first = monitors.first {
            self.selectedID = first.id
        }

        self.hasAccessibility = AXIsProcessTrusted()
        if !hasAccessibility {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }

        syncAccessibilityPolling()

        // macOS posts a notification whenever the Accessibility permission list changes: re-check immediately even when the timer is stopped.
        accessibilityObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // The permission state updates slightly after the system notification.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                Task { @MainActor [weak self] in
                    self?.checkAccessibility()
                }
            }
        }
    }

    deinit {
        permCheckTimer?.invalidate()
        if let observer = accessibilityObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    private func syncAccessibilityPolling() {
        let ready = hasAccessibility && KeyInterceptor.shared.currentTap != nil
        if ready {
            permCheckTimer?.invalidate()
            permCheckTimer = nil
        } else if permCheckTimer == nil {
            let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.checkAccessibility()
                }
            }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            permCheckTimer = t
        }
    }

    // MARK: - Accessibility Check

    public func checkAccessibility() {
        let trusted = AXIsProcessTrusted()
        if self.hasAccessibility != trusted {
            self.hasAccessibility = trusted
            appLog("🔐 Accessibility status changed to: \(trusted)")
        }
        if trusted && KeyInterceptor.shared.currentTap == nil {
            KeyInterceptor.shared.start()
        }
        syncAccessibilityPolling()
    }

    public func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Refresh Displays

    /// External displays as WindowServer sees them right now: `online` = attached (mirror mode included),
    /// `awake` = the subset not asleep. Virtual displays from other apps are excluded.
    /// Reads live state, so callers do not depend on `monitors`, which is only as fresh as the last refresh.
    public nonisolated static func externalDisplayState() -> ExternalDisplayState {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return ExternalDisplayState() }
        let online = ids.prefix(Int(count)).filter { id in
            let isVirtual = CGDisplayVendorNumber(id) == 0x1234 && CGDisplayModelNumber(id) == 0x5678
            return CGDisplayIsBuiltin(id) == 0 && !isVirtual
        }
        return ExternalDisplayState(online: online, awake: online.filter { CGDisplayIsAsleep($0) == 0 })
    }

    /// True when every online display is asleep (screen off, or lid closed with no external display).
    public nonisolated static func allDisplaysAsleep() -> Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success, count > 0 else { return false }
        return ids.prefix(Int(count)).allSatisfy { CGDisplayIsAsleep($0) != 0 }
    }

    private var settledRefresh: DispatchWorkItem?
    private var lastLoggedDisplaySummary = ""

    /// Called for every display reconfiguration callback. Refreshes now, then once more after the burst of callbacks
    /// settles: unplugging a dock can leave a mid-change snapshot (wrong display count) until the next display change.
    public func refreshAfterReconfiguration() {
        refreshDisplays()
        settledRefresh?.cancel()
        let work = DispatchWorkItem {
            Task { @MainActor in DisplayManager.shared.refreshDisplays() }
        }
        settledRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    public func refresh() {
        isRefreshing = true
        refreshDisplays()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.isRefreshing = false
        }
    }

    public func refreshDisplays() {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        // SLSGetDisplayList lists ALL monitors, including ones that are no longer connected (skipped below)
        _ = SLSGetDisplayList(16, &displayIDs, &count)

        let physicalExternalNames = getAppleSiliconExternalDisplayNames()
        var externalIdx = 0
        var updatedList: [DisplayInfo] = []

        for i in 0..<Int(count) {
            let id = displayIDs[i]
            let isBuiltIn = CGDisplayIsBuiltin(id) != 0
            let isActive = (CGDisplayIsActive(id) != 0)
            let bounds = CGDisplayBounds(id)

            let hasValidSize = (bounds.width > 10 && bounds.height > 10)

            let vendor = CGDisplayVendorNumber(id)
            let model = CGDisplayModelNumber(id)
            let isVirtualDisplay = (vendor == 0x1234 && model == 0x5678)

            // Skip virtual displays created by other software
            if isVirtualDisplay {
                cachedDisplayNames.removeValue(forKey: id)
                cachedDisplayResolutions.removeValue(forKey: id)
                continue
            }

            // WindowServer keeps listing a display after it is unplugged or turned off. Show only the online ones;
            // online (not active) keeps displays that are asleep or mirroring another one.
            guard CGDisplayIsOnline(id) != 0 else { continue }

            var currentExtIdx: Int? = nil
            if !isBuiltIn && !isVirtualDisplay {
                currentExtIdx = externalIdx
                externalIdx += 1
            }

            let name = getDisplayName(
                for: id,
                isBuiltIn: isBuiltIn,
                externalIndex: currentExtIdx,
                physicalNames: physicalExternalNames
            )

            // Cache metadata when active or has real dimensions
            if hasValidSize {
                cachedDisplayNames[id] = name
                cachedDisplayResolutions[id] = "\(Int(bounds.width)) × \(Int(bounds.height))"
            }

            let resolution: String
            if hasValidSize {
                resolution = "\(Int(bounds.width)) × \(Int(bounds.height))"
            } else {
                resolution = cachedDisplayResolutions[id] ?? tr("Soft-disconnected")
            }

            // Load cached brightness from UserDefaults or in-memory cache
            if brightnessCache[id] == nil {
                if let saved = UserDefaults.standard.object(forKey: "brightness_\(id)") as? Double {
                    brightnessCache[id] = saved
                }
            }

            let currentBrightness: Double
            if isBuiltIn {
                currentBrightness = isActive ? getBuiltInBrightness(displayID: id) : (brightnessCache[id] ?? 0.8)
            } else {
                currentBrightness = brightnessCache[id] ?? 0.8
            }

            let displayExtIndex = currentExtIdx.map { $0 + 1 }

            updatedList.append(DisplayInfo(
                id: id,
                name: cachedDisplayNames[id] ?? name,
                isBuiltIn: isBuiltIn,
                brightness: currentBrightness,
                isConnected: isActive,
                resolution: resolution,
                externalIndex: displayExtIndex,
                isVirtual: isVirtualDisplay
            ))
        }

        updatedList.sort { a, b in
            if a.isBuiltIn != b.isBuiltIn { return a.isBuiltIn }
            return a.id < b.id
        }

        // Includes offline displays: one that comes back must not have its already dimmed table captured as the original.
        let knownIDs = Set(displayIDs.prefix(Int(count)))
        originalGamma = originalGamma.filter { knownIDs.contains($0.key) }

        self.monitors = updatedList
        DisplayModeManager.shared.refresh(displays: updatedList.filter(\.isConnected).map(\.id))
        // Log only real changes (one reconfiguration fires several callbacks), with enough per-display state
        // to explain later decisions such as the external-display alert.
        let summary = updatedList.map { d in
            "\(d.id):\(d.isBuiltIn ? "builtin" : "external")\(d.isConnected ? "" : ",inactive")\(CGDisplayIsAsleep(d.id) != 0 ? ",asleep" : "")"
        }.joined(separator: " ")
        if summary != lastLoggedDisplaySummary {
            lastLoggedDisplaySummary = summary
            appLog("🖥 Displays changed. Total: \(updatedList.count) (Active: \(updatedList.filter { $0.isConnected }.count)) [\(summary)]")
        }

        // Keep the selection of a display that went offline, so it applies again when the display returns;
        // `selectedMonitor` falls back to the first one meanwhile.
        if selectedID == nil {
            selectedID = updatedList.first?.id
        }
    }

    // MARK: - Selection

    public func selectMonitor(_ monitor: DisplayInfo) {
        selectedID = monitor.id
    }

    public var selectedMonitor: DisplayInfo? {
        monitors.first { $0.id == selectedID } ?? monitors.first
    }

    // MARK: - Display Name Lookup via IOKit (Apple Silicon & Intel)

    private func getAppleSiliconExternalDisplayNames() -> [String] {
        var names: [String] = []
        var iter = io_iterator_t()
        let matching = IOServiceMatching("AppleDisplayConnectionManager")
        if IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == kIOReturnSuccess {
            var service = IOIteratorNext(iter)
            while service != 0 {
                var props: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                   let dict = props?.takeRetainedValue() as? [String: Any] {
                    if let mapping = dict["ConnectionMapping"] as? [[String: Any]] {
                        for m in mapping {
                            if let name = m["ProductName"] as? String, !name.isEmpty {
                                names.append(name)
                            }
                        }
                    }
                }
                IOObjectRelease(service)
                service = IOIteratorNext(iter)
            }
            IOObjectRelease(iter)
        }
        return names
    }

    private func getDisplayName(
        for displayID: CGDirectDisplayID,
        isBuiltIn: Bool,
        externalIndex: Int? = nil,
        physicalNames: [String] = []
    ) -> String {
        if isBuiltIn { return tr("Built-in Retina Display") }

        let vendor = CGDisplayVendorNumber(displayID)
        let model  = CGDisplayModelNumber(displayID)
        if vendor == 0x1234 && model == 0x5678 {
            return tr("Virtual Display")
        }

        // 1. Native AppKit NSScreen lookup (Most accurate for each specific active display)
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
               num == displayID {
                let localized = screen.localizedName
                if !localized.isEmpty && localized != "Display" {
                    return localized
                }
            }
        }

        // 2. Cached display name from previous active session
        if let cached = cachedDisplayNames[displayID], !cached.isEmpty, cached != "External Display" {
            return cached
        }

        // 3. Try classic IODisplayConnect (matched by target vendor + model)
        let targetVendor = CGDisplayVendorNumber(displayID)
        let targetModel  = CGDisplayModelNumber(displayID)

        var iter = io_iterator_t()
        if IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IODisplayConnect"),
            &iter
        ) == kIOReturnSuccess {
            defer { IOObjectRelease(iter) }
            var service = IOIteratorNext(iter)
            while service != 0 {
                defer {
                    IOObjectRelease(service)
                    service = IOIteratorNext(iter)
                }

                guard let infoRef = LeanPlatform.IODisplayCreateInfoDictionary(service, kIODisplayOnlyPreferredName) else {
                    continue
                }
                let info = infoRef.takeRetainedValue() as NSDictionary

                guard let v = info[kDisplayVendorIDKey] as? UInt32,
                      let m = info[kDisplayProductIDKey] as? UInt32,
                      v == targetVendor, m == targetModel else {
                    continue
                }

                if let names = info[kDisplayProductNameKey] as? [String: String],
                   let name = names.values.first, !name.isEmpty {
                    return name
                }
            }
        }

        // 4. Fallback to physical external names list matching by specific monitor index
        if let idx = externalIndex, idx >= 0, idx < physicalNames.count {
            let name = physicalNames[idx]
            if !name.isEmpty {
                return name
            }
        }

        let fallbackNum = (externalIndex ?? 0) + 1
        return tr("External Display \(fallbackNum)")
    }

    // MARK: - Built-in Brightness via DisplayServices (Apple Silicon Native)

    private func getBuiltInBrightness(displayID: CGDirectDisplayID) -> Double {
        if let getFn = dsGetBrightness {
            var val: Float = 0.5
            if getFn(displayID, &val) == 0 {
                return Double(val)
            }
        }
        return 0.5
    }

    private func setBuiltInBrightness(displayID: CGDirectDisplayID, value: Float) {
        if let setFn = dsSetBrightness {
            _ = setFn(displayID, max(0.0, min(1.0, value)))
        }
    }

    // MARK: - External Brightness via CoreGraphics Hardware Gamma LUT

    /// Below this level the screen is almost black and users may think it is broken.
    private static let minimumGammaBrightness = 0.15

    /// Original gamma table of each display (from its ColorSync profile), captured the first time brightness is changed.
    private var originalGamma: [CGDirectDisplayID: (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue])] = [:]

    /// Only restore the ColorSync gamma table when LeanMac really adjusted an external display's brightness.
    public func restoreHardwareGammaIfNeeded() {
        guard !originalGamma.isEmpty else { return }
        originalGamma.removeAll()
        CGDisplayRestoreColorSyncSettings()
    }

    /// Multiply the original gamma table by the brightness factor to keep the ColorSync calibration (instead of overwriting it with a straight line).
    private func setHardwareGamma(displayID: CGDirectDisplayID, brightness: Double) {
        let original = originalGamma[displayID] ?? captureGamma(displayID)
        originalGamma[displayID] = original

        let factor = CGGammaValue(max(Self.minimumGammaBrightness, min(1.0, brightness)))
        var red = original.red.map { $0 * factor }
        var green = original.green.map { $0 * factor }
        var blue = original.blue.map { $0 * factor }
        _ = CGSetDisplayTransferByTable(displayID, UInt32(red.count), &red, &green, &blue)
    }

    private func captureGamma(_ displayID: CGDirectDisplayID) -> (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue]) {
        let capacity = max(Int(CGDisplayGammaTableCapacity(displayID)), 2)
        var red = [CGGammaValue](repeating: 0, count: capacity)
        var green = red, blue = red
        var count: UInt32 = 0
        if CGGetDisplayTransferByTable(displayID, UInt32(capacity), &red, &green, &blue, &count) == .success, count >= 2 {
            let n = Int(count)
            return (Array(red.prefix(n)), Array(green.prefix(n)), Array(blue.prefix(n)))
        }
        // Linear fallback when the current gamma table cannot be read.
        let ramp = (0..<256).map { CGGammaValue($0) / 255 }
        return (ramp, ramp, ramp)
    }

    // MARK: - Unified Brightness Setter

    public func setBrightness(_ value: Double, for monitor: DisplayInfo) {
        let clamped = max(0.0, min(1.0, value))
        guard let idx = monitors.firstIndex(where: { $0.id == monitor.id }) else { return }
        monitors[idx].brightness = clamped
        brightnessCache[monitor.id] = clamped
        UserDefaults.standard.set(clamped, forKey: "brightness_\(monitor.id)")

        // Only apply hardware changes if monitor is active
        guard monitors[idx].isConnected else { return }

        appLog("💡 Setting brightness to \(Int(clamped * 100))% for '\(monitor.name)' (isBuiltIn: \(monitor.isBuiltIn))")

        if monitor.isBuiltIn {
            setBuiltInBrightness(displayID: monitor.id, value: Float(clamped))
        } else {
            setHardwareGamma(displayID: monitor.id, brightness: clamped)
        }
    }

    // MARK: - Keyboard F1 / F2 Brightness Handler

    /// Called by KeyInterceptor when F1 (isUp == false, brightness down) or F2 (isUp == true, brightness up) is pressed.
    /// Returns true if handled and swallowed (external display), or false to let macOS handle natively (built-in screen).
    public func handleBrightnessKey(isUp: Bool) -> Bool {
        let targetMonitor: DisplayInfo?
        let mouseLoc = NSEvent.mouseLocation

        if isCursorBased {
            let screenUnderMouse = NSScreen.screens.first { NSMouseInRect(mouseLoc, $0.frame, false) }
            let screenDisplayID = screenUnderMouse?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID

            if let did = screenDisplayID, let m = monitors.first(where: { $0.id == did }) {
                targetMonitor = m
            } else {
                targetMonitor = selectedMonitor
            }
        } else {
            targetMonitor = selectedMonitor
        }

        guard let monitor = targetMonitor, monitor.isConnected else {
            appLog("⚠️ handleBrightnessKey: Target monitor is nil or disconnected.")
            return false
        }

        appLog("🎯 handleBrightnessKey: isUp=\(isUp) | target='\(monitor.name)' (builtin=\(monitor.isBuiltIn)) | mouse=\(mouseLoc)")

        // Step brightness by 1/16 (6.25% - standard Apple block)
        let step = 0.0625
        let current = monitor.brightness
        // F2 = isUp (increase), F1 = !isUp (decrease)
        let newBrightness = max(0.0, min(1.0, isUp ? (current + step) : (current - step)))

        setBrightness(newBrightness, for: monitor)

        let targetScreen = NSScreen.screens.first { s in
            let did = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            return did == monitor.id
        } ?? NSScreen.main
        OSDManager.shared.show(title: monitor.name, brightness: newBrightness, on: targetScreen)

        return true
    }

    // MARK: - Quick Presets

    public func setQuickBrightness(_ percent: Double, for monitor: DisplayInfo) {
        setBrightness(percent, for: monitor)
    }
}

/// Snapshot of the external displays attached right now (see `DisplayManager.externalDisplayState()`).
public struct ExternalDisplayState: Equatable, Sendable {
    public var online: [UInt32] = []
    public var awake: [UInt32] = []
    public init(online: [UInt32] = [], awake: [UInt32] = []) {
        self.online = online
        self.awake = awake
    }
}
