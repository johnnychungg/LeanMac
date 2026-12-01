// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics
import AppKit
import LeanDomain

// Apple standard definitions from ev_keymap.h:
private let NX_SYSDEFINED: UInt32 = 14
private let NX_KEYTYPE_BRIGHTNESS_UP: Int32 = 2
private let NX_KEYTYPE_BRIGHTNESS_DOWN: Int32 = 3

// The tap runs on the main run loop, where the feature managers also mutate this state.
@MainActor
final class KeyboardInteractionState {
    static let shared = KeyboardInteractionState()

    var altTabEnabled = true
    var altTabVisible = false
    var cursorBrightnessEnabled = true
    var screenshotEnabled = true
    var screenshotActive = false
    var screenshotEditingText = false
    var spacePressed = false
    var activeModifierMask: CGEventFlags?
    var tap: CFMachPort?
    var lastSnapArrowKey: Int64 = 0
    var lastSnapArrowTime: TimeInterval = 0
    var finderCutPasteEnabled = true
    var finderCutActive = false
    var synthesizingEvent = false
    var shortcutConfiguration = ShortcutConfiguration()
    var recordingShortcut = false
    var windowSnapEnabled = true

    private init() {}
}

// MARK: - Event Tap Callback (Session level, zero main-sync)
//
// The tap only borrows `event` from WindowServer — always hand it back with
// passUnretained. passRetained adds an extra retain that is never balanced, so
// every key/mouse event (plus its HIDEvent) leaks and memory grows forever.

private func eventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard Thread.isMainThread else { return Unmanaged.passUnretained(event) }
    return MainActor.assumeIsolated { handleKeyboardEvent(type: type, event: event) }
}

@MainActor
private func handleKeyboardEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
    let state = KeyboardInteractionState.shared
    // 0. Synthetic event bypass: allow LeanMac-synthesized events (e.g. Cmd+C, Opt+Cmd+V) to pass through without interception
    if state.synthesizingEvent {
        return Unmanaged.passUnretained(event)
    }

    // 1. Safety handler for system tap disable
    if type == .tapDisabledByUserInput {
        // User revoked permission in System Settings -> STOP cleanly! Do NOT fight WindowServer!
        appLog("⚠️ EventTap was disabled by user/system in Accessibility settings. Stopping.")
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                KeyInterceptor.shared.stop()
            }
        }
        return Unmanaged.passUnretained(event)
    }

    if type == .tapDisabledByTimeout {
        // Timeout from macOS -> Re-enable safely
        if let tap = state.tap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        // Key-up events may have been missed while the tap was off: drop any half-finished HUD interaction
        // so the switcher cannot stay open waiting for a modifier release that already happened.
        if state.altTabVisible {
            state.altTabVisible = false
            state.activeModifierMask = nil
            DispatchQueue.main.async { WindowManager.shared.cancel() }
        }
        return Unmanaged.passUnretained(event)
    }

    // Recording owns keyboard events before any global shortcuts or HUD navigation.
    if state.recordingShortcut {
        if type == .keyDown {
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags
            let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            DispatchQueue.main.async { ShortcutRecorder.shared.receive(code, flags: flags, repeated: repeated) }
            return nil
        }
        if type == .keyUp || type == .flagsChanged { return nil }
    }

    // Let the native text editor receive typing, Space, IME, clipboard and undo keys.
    // Escape/Return are handled by the editor; mouse events still follow the normal tap path.
    if state.screenshotActive && state.screenshotEditingText &&
        (type == .keyDown || type == .keyUp || type == .flagsChanged) {
        return Unmanaged.passUnretained(event)
    }

    if type == .flagsChanged {
        let flags = event.flags
        if !flags.contains(.maskControl) || !flags.contains(.maskAlternate) {
            state.lastSnapArrowKey = 0
            state.lastSnapArrowTime = 0
        }
    }

    // Cursor brightness owns its exact chord while enabled. Other function keys pass through.
    if type == .keyDown && !state.screenshotActive && !state.altTabVisible && state.cursorBrightnessEnabled {
        let binding = ShortcutBinding(UInt16(event.getIntegerValueField(.keyboardEventKeycode)), event.flags)
        if let isUp = binding.cursorBrightnessDirection {
            DispatchQueue.main.async { _ = DisplayManager.shared.handleBrightnessKey(isUp: isUp) }
            return nil
        }
    }

    // One shared, exact-match registry drives all configurable global shortcuts.
    if type == .keyDown && !state.screenshotActive,
       let match = configuredShortcutMatch(UInt16(event.getIntegerValueField(.keyboardEventKeycode)), flags: event.flags) {
        if match.action == .switchWindows {
            state.activeModifierMask = match.binding.holdFlags
            state.altTabVisible = true
            DispatchQueue.main.async { WindowManager.shared.handleShortcut(isShift: match.reversed) }
        } else {
            var action = match.action
            let key = Int64(match.binding.keyCode)
            if state.shortcutConfiguration.usesDefaultArrowChords && (123...126).contains(key) &&
                match.binding.flags == [.maskControl, .maskAlternate] {
                let now = Date().timeIntervalSince1970
                if now - state.lastSnapArrowTime <= 0.65 && state.lastSnapArrowKey != key {
                    let pair = Set([state.lastSnapArrowKey, key])
                    if pair == Set([123,126]) { action = .topLeft }
                    else if pair == Set([124,126]) { action = .topRight }
                    else if pair == Set([123,125]) { action = .bottomLeft }
                    else if pair == Set([124,125]) { action = .bottomRight }
                }
                state.lastSnapArrowKey = action == match.action ? key : 0
                state.lastSnapArrowTime = now
            } else { state.lastSnapArrowKey = 0 }
            // Holding a trigger should not repeatedly toggle a panel on/off.
            let repeats = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if !repeats || action.snapAction != nil {
                let requested = action
                DispatchQueue.main.async { ShortcutManager.shared.perform(requested) }
            }
        }
        return nil
    }

    // 3. AltTab Window Switching (Command + Tab or Option + Tab)
    if state.altTabEnabled && !state.screenshotActive {
        if type == .flagsChanged {
            let flags = event.flags
            if let activeMask = state.activeModifierMask {
                let isStillHeld = flags.intersection(activeMask) == activeMask

                if !isStillHeld {
                    state.activeModifierMask = nil
                    if state.altTabVisible {
                        state.altTabVisible = false
                        DispatchQueue.main.async {
                            WindowManager.shared.handleModifierReleased()
                        }
                    }
                }
            }
        }

        if type == .keyDown {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

            // Keyboard navigation when AltTab HUD is active
            if state.altTabVisible {
                if keyCode == 53 { // Esc
                    state.altTabVisible = false
                    state.activeModifierMask = nil
                    DispatchQueue.main.async {
                        WindowManager.shared.cancel()
                    }
                    return nil
                } else if keyCode == 50 { // ` or ~ (Tilde) -> cycle backward
                    DispatchQueue.main.async {
                        WindowManager.shared.selectPrevious()
                    }
                    return nil
                } else if keyCode == 123 { // Left Arrow
                    DispatchQueue.main.async {
                        WindowManager.shared.selectPrevious()
                    }
                    return nil
                } else if keyCode == 124 { // Right Arrow
                    DispatchQueue.main.async {
                        WindowManager.shared.selectNext()
                    }
                    return nil
                } else if keyCode == 126 { // Up Arrow -> Move to row above
                    DispatchQueue.main.async {
                        WindowManager.shared.selectUp()
                    }
                    return nil
                } else if keyCode == 125 { // Down Arrow -> Move to row below
                    DispatchQueue.main.async {
                        WindowManager.shared.selectDown()
                    }
                    return nil
                } else if keyCode == 13 { // W key (Close window)
                    DispatchQueue.main.async {
                        WindowManager.shared.closeSelectedWindow()
                    }
                    return nil
                } else if keyCode == 12 { // Q key (Quit app)
                    DispatchQueue.main.async {
                        WindowManager.shared.quitSelectedApp()
                    }
                    return nil
                }
            }
        }
    }

    // 4. Media Keys (Brightness UP/DOWN F1/F2)
    if type.rawValue == NX_SYSDEFINED {
        guard let nsEvent = NSEvent(cgEvent: event) else {
            return Unmanaged.passUnretained(event)
        }

        if nsEvent.subtype.rawValue == 8 {
            let data1 = nsEvent.data1
            let keyCode = Int32((data1 & 0xFFFF0000) >> 16)
            let keyFlags = (data1 & 0x0000FFFF)
            let keyState = (((keyFlags & 0xFF00) >> 8)) == 0x0A

            if keyState && state.cursorBrightnessEnabled && !state.screenshotActive && !state.altTabVisible,
               event.flags.intersection(ShortcutBinding.modifierMask) == .maskCommand,
               keyCode == NX_KEYTYPE_BRIGHTNESS_UP || keyCode == NX_KEYTYPE_BRIGHTNESS_DOWN {
                let isUp = keyCode == NX_KEYTYPE_BRIGHTNESS_UP
                DispatchQueue.main.async { _ = DisplayManager.shared.handleBrightnessKey(isUp: isUp) }
                return nil
            }
        }
    }

    // 5. Spacebar tracking for Screenshot Mode (Holding Space to Move Selection)
    if type == .keyDown || type == .keyUp {
        let keycode = event.getIntegerValueField(.keyboardEventKeycode)
        if keycode == 49 { // Space
            let isDown = (type == .keyDown)
            if state.spacePressed != isDown {
                state.spacePressed = isDown
                DispatchQueue.main.async {
                    ScreenshotManager.shared.isSpaceHeld = isDown
                }
            }
            if state.screenshotActive {
                return nil // Swallow Space in screenshot mode
            }
        }
    }

    // 6. Screenshot and Finder shortcuts
    if type == .keyDown {
        let keycode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags

        // Screenshot Active Hotkeys (LightShot Mode: Esc to cancel, ⌘C to copy, ⌘V/⌘S to save, ⌘Z to undo)
        if state.screenshotActive {
            let hasCmd = flags.contains(.maskCommand)
            let hasCtrl = flags.contains(.maskControl)
            let hasAlt = flags.contains(.maskAlternate)
            let hasShift = flags.contains(.maskShift)

            // Esc (keycode 53) -> Cancel capture
            if keycode == 53 && !hasCmd && !hasCtrl && !hasAlt && !hasShift {
                DispatchQueue.main.async {
                    ScreenshotManager.shared.cancelCapture()
                }
                return nil
            }

            // ⌘C (keycode 8) -> Copy high-res cropped screenshot to clipboard
            if hasCmd && !hasCtrl && !hasAlt && !hasShift && keycode == 8 {
                DispatchQueue.main.async {
                    ScreenshotManager.shared.copyToClipboard()
                }
                return nil
            }

            // ⌘V (keycode 9) -> Save high-res screenshot to Downloads/Screenshots
            if hasCmd && !hasCtrl && !hasAlt && !hasShift && keycode == 9 {
                DispatchQueue.main.async {
                    ScreenshotManager.shared.saveToDownloads()
                }
                return nil
            }

            // ⌘S (keycode 1) -> Save high-res screenshot to Downloads/Screenshots
            if hasCmd && !hasCtrl && !hasAlt && !hasShift && keycode == 1 {
                DispatchQueue.main.async {
                    ScreenshotManager.shared.saveToDownloads()
                }
                return nil
            }

            // ⌘Z (keycode 6) -> Undo last stroke
            if hasCmd && !hasCtrl && !hasAlt && !hasShift && keycode == 6 {
                DispatchQueue.main.async {
                    ScreenshotManager.shared.undoLastStroke()
                }
                return nil
            }

            // Tab (keycode 48) -> Switch to next screen if multiple displays connected
            if !hasCmd && !hasCtrl && !hasAlt && !hasShift && keycode == 48 {
                DispatchQueue.main.async {
                    ScreenshotManager.shared.switchScreen()
                }
                return nil
            }

            // In screenshot mode, swallow all other bare typing to prevent accidental shortcuts
            return nil
        }

        // Finder Cut & Paste (Windows-style ⌘X ➔ ⌘V)
        if state.finderCutPasteEnabled {
            let hasCmd = flags.contains(.maskCommand)
            let hasCtrl = flags.contains(.maskControl)
            let hasAlt = flags.contains(.maskAlternate)
            let hasShift = flags.contains(.maskShift)

            // Esc (keycode 53) -> Cancel pending cut in Finder
            if keycode == 53 && state.finderCutActive && !hasCmd && !hasCtrl && !hasAlt {
                if FinderCutPasteManager.isFinderFrontmost() {
                    DispatchQueue.main.async {
                        FinderCutPasteManager.shared.cancelCut(quiet: false)
                    }
                    return nil
                }
            }

            // Command-only shortcuts (no Option, no Control, no Shift)
            if hasCmd && !hasCtrl && !hasAlt && !hasShift {
                // ⌘X (keycode 7) -> Cut file(s) in Finder
                if keycode == 7 {
                    if FinderCutPasteManager.isFinderFrontmost() {
                        if !FinderCutPasteManager.isFinderEditingText() {
                            DispatchQueue.main.async {
                                FinderCutPasteManager.shared.triggerCut()
                            }
                            return nil // Swallow ⌘X so macOS doesn't beep
                        }
                    }
                }

                // ⌘V (keycode 9) -> Paste/Move cut file(s) in Finder
                if keycode == 9 && state.finderCutActive {
                    if FinderCutPasteManager.isFinderFrontmost() {
                        if !FinderCutPasteManager.isFinderEditingText() {
                            DispatchQueue.main.async {
                                FinderCutPasteManager.shared.triggerPaste()
                            }
                            return nil // Swallow ⌘V
                        }
                    }
                }

                // ⌘C (keycode 8) -> Manual copy cancels any cut state
                if keycode == 8 && state.finderCutActive {
                    DispatchQueue.main.async {
                        FinderCutPasteManager.shared.cancelCut(quiet: true)
                    }
                }
            }
        }

    }

    return Unmanaged.passUnretained(event)
}

// Kept separate from dispatch so matching/feature toggles can be tested without moving windows.
@MainActor
func configuredShortcutMatch(_ key: UInt16, flags: CGEventFlags) -> ShortcutMatch? {
    guard let match = KeyboardInteractionState.shared.shortcutConfiguration.match(key, flags: flags) else { return nil }
    let enabled: Bool
    switch match.action {
    case .screenshot: enabled = KeyboardInteractionState.shared.screenshotEnabled
    case .switchWindows: enabled = KeyboardInteractionState.shared.altTabEnabled
    default: enabled = KeyboardInteractionState.shared.windowSnapEnabled
    }
    return enabled ? match : nil
}

// MARK: - KeyInterceptor Singleton

@MainActor
public class KeyInterceptor {
    public static let shared = KeyInterceptor()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    public var currentTap: CFMachPort? {
        return eventTap
    }

    private init() {}

    public func updateSettings() {
        KeyboardInteractionState.shared.altTabEnabled = (UserDefaults.standard.object(forKey: "alttab_enabled") as? Bool) ?? true
        KeyboardInteractionState.shared.finderCutPasteEnabled = (UserDefaults.standard.object(forKey: "finder_cut_paste_enabled") as? Bool) ?? true
        KeyboardInteractionState.shared.shortcutConfiguration = ShortcutManager.shared.configuration
        KeyboardInteractionState.shared.windowSnapEnabled = (UserDefaults.standard.object(forKey: "window_snap_enabled") as? Bool) ?? true
        KeyboardInteractionState.shared.cursorBrightnessEnabled = (UserDefaults.standard.object(forKey: "cursor_based_brightness") as? Bool) ?? true
        KeyboardInteractionState.shared.screenshotEnabled = (UserDefaults.standard.object(forKey: "screenshot_enabled") as? Bool) ?? true
    }

    private var tapRetryCount = 0

    public func start() {
        guard eventTap == nil else { return }

        updateSettings()

        // Listen for Media Keys, KeyDowns, KeyUps, FlagsChanged, and 
        let keyMask: UInt64 = (UInt64(1) << UInt64(NX_SYSDEFINED)) |
                              (UInt64(1) << UInt64(CGEventType.keyDown.rawValue)) |
                              (UInt64(1) << UInt64(CGEventType.keyUp.rawValue)) |
                              (UInt64(1) << UInt64(CGEventType.flagsChanged.rawValue))
        let mask: UInt64 = keyMask

        // EXCLUSIVELY use .cgSessionEventTap for user-session safety!
        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: eventTapCallback,
            userInfo: nil
        )

        guard let validTap = tap else {
            let trusted = AXIsProcessTrusted()
            // Back off (1.5s, 3s, … capped at 30s) and log only the first failure, so a missing permission
            // does not spam the log or wake the app every 1.5 seconds forever.
            if tapRetryCount == 0 {
                appLog("⚠️ KeyInterceptor: Could not create session CGEventTap (AXIsProcessTrusted=\(trusted)). Retrying with backoff.")
            }
            let delay = min(30.0, 1.5 * pow(2.0, Double(min(tapRetryCount, 5))))
            tapRetryCount += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.start()
            }
            return
        }

        tapRetryCount = 0
        self.eventTap = validTap
        KeyboardInteractionState.shared.tap = validTap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, validTap, 0)
        self.runLoopSource = source

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: validTap, enable: true)
        appLog("✅ KeyInterceptor: Active on Session level (Safe, no deadlocks).")
    }

    public func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            self.eventTap = nil
            self.runLoopSource = nil
            KeyboardInteractionState.shared.tap = nil
            appLog("⏹ KeyInterceptor stopped.")
        }
    }
}
