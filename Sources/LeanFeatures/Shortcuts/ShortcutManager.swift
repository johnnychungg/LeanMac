// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Carbon
import Combine
import LeanDomain

struct ShortcutBinding: Codable, Equatable, Hashable {
    let keyCode: UInt16
    let modifiers: UInt64
    static let modifierMask: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
    init(_ keyCode: UInt16, _ flags: CGEventFlags) {
        self.keyCode = keyCode == 131 ? 118 : keyCode // Some keyboards report F4 as 131.
        self.modifiers = flags.intersection(Self.modifierMask).rawValue
    }
    var flags: CGEventFlags { CGEventFlags(rawValue: modifiers) }
    var holdFlags: CGEventFlags { flags.subtracting(.maskShift) }
    var cursorBrightnessDirection: Bool? {
        guard flags == .maskCommand else { return nil }
        switch keyCode {
        case 122, 144: return false
        case 120, 145: return true
        default: return nil
        }
    }
    var title: String {
        let prefix = [(CGEventFlags.maskControl, "⌃"), (.maskAlternate, "⌥"), (.maskShift, "⇧"), (.maskCommand, "⌘")]
            .filter { flags.contains($0.0) }.map { $0.1 }.joined()
        return prefix + Self.keyName(keyCode)
    }
    static let functionKeys: [UInt16: String] = [122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",103:"F11",111:"F12",105:"F13",107:"F14",113:"F15",106:"F16",64:"F17",79:"F18",80:"F19",90:"F20"]
    static func keyName(_ code: UInt16) -> String {
        let special: [UInt16: String] = [36:"↩",48:"Tab",49:"Space",51:"⌫",53:"Esc",76:"Num ↩",117:"⌦",123:"←",124:"→",125:"↓",126:"↑",115:"Home",119:"End",116:"PgUp",121:"PgDn",71:"Clear"]
        if let name = special[code] ?? functionKeys[code] { return name }
        // Resolve physical keycodes using the active ASCII-capable keyboard layout.
        let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        if let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
            let layout = UnsafeRawPointer(CFDataGetBytePtr(data)).assumingMemoryBound(to: UCKeyboardLayout.self)
            var dead: UInt32 = 0, length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            if UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars) == noErr, length > 0 {
                let label = String(utf16CodeUnits: chars, count: length).uppercased()
                return (65...92).contains(code) ? "Num " + label : label
            }
        }
        return "Key \(code)"
    }
}

enum ShortcutAction: String, CaseIterable, Codable, Identifiable {
    case screenshot, switchWindows
    case leftHalf, rightHalf, topHalf, bottomHalf, maximize, center, restoreWindow
    case topLeft, topRight, bottomLeft, bottomRight
    case nextDisplay, previousDisplay
    var id: String { rawValue }
    var title: String {
        switch self {
        case .screenshot: return tr("Screenshot")
        case .switchWindows: return tr("Switch windows")
        case .leftHalf: return tr("Left half")
        case .rightHalf: return tr("Right half")
        case .topHalf: return tr("Top half")
        case .bottomHalf: return tr("Bottom half")
        case .maximize: return tr("Maximize window")
        case .center: return tr("Center")
        case .restoreWindow: return tr("Restore window size")
        case .topLeft: return tr("Top left")
        case .topRight: return tr("Top right")
        case .bottomLeft: return tr("Bottom left")
        case .bottomRight: return tr("Bottom right")
        case .nextDisplay: return tr("Next display")
        case .previousDisplay: return tr("Previous display")
        }
    }
    var defaults: [ShortcutBinding] {
        let co: CGEventFlags = [.maskControl, .maskAlternate]
        let oc: CGEventFlags = [.maskAlternate, .maskCommand]
        switch self {
        case .screenshot: return [.init(UInt16(kVK_ANSI_4), [.maskCommand, .maskShift]), .init(118, [])]
        case .switchWindows: return [.init(48, .maskCommand), .init(48, .maskAlternate)]
        case .leftHalf: return [.init(123, co)]
        case .rightHalf: return [.init(124, co)]
        case .topHalf: return [.init(126, co)]
        case .bottomHalf: return [.init(125, co)]
        case .maximize: return [36,76].map { .init($0, co) }
        case .center: return [.init(8, co)]
        case .restoreWindow: return [.init(51, co)]
        case .topLeft: return [32,89].map { .init($0, co) }
        case .topRight: return [34,92].map { .init($0, co) }
        case .bottomLeft: return [38,83].map { .init($0, co) }
        case .bottomRight: return [40,85].map { .init($0, co) }
        case .nextDisplay: return [124,126].flatMap { [ShortcutBinding($0, oc), .init($0, oc.union(.maskControl))] }
        case .previousDisplay: return [123,125].flatMap { [ShortcutBinding($0, oc), .init($0, oc.union(.maskControl))] }
        }
    }
    var snapAction: SnapAction? {
        switch self {
        case .leftHalf: return .leftHalf
        case .rightHalf: return .rightHalf
        case .topHalf: return .topHalf
        case .bottomHalf: return .bottomHalf
        case .maximize: return .maximize
        case .center: return .center
        case .restoreWindow: return .restore
        case .topLeft: return .topLeft
        case .topRight: return .topRight
        case .bottomLeft: return .bottomLeft
        case .bottomRight: return .bottomRight
        default: return nil
        }
    }
}

struct ShortcutMatch {
    let action: ShortcutAction
    let binding: ShortcutBinding
    let reversed: Bool
}

struct ShortcutConfiguration {
    var bindings: [ShortcutAction: [ShortcutBinding]] = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, $0.defaults) })
    func match(_ key: UInt16, flags: CGEventFlags) -> ShortcutMatch? {
        let input = ShortcutBinding(key, flags)
        for action in ShortcutAction.allCases {
            for binding in bindings[action] ?? [] {
                if input == binding { return .init(action: action, binding: binding, reversed: false) }
                if action == .switchWindows && input.keyCode == binding.keyCode && input.flags == binding.flags.union(.maskShift) {
                    return .init(action: action, binding: binding, reversed: true)
                }
            }
        }
        return nil
    }
    // Preserve the old two-arrow quarter gesture only while its component bindings remain defaults.
    var usesDefaultArrowChords: Bool {
        [ShortcutAction.leftHalf, .rightHalf, .topHalf, .bottomHalf, .topLeft, .topRight, .bottomLeft, .bottomRight]
            .allSatisfy { bindings[$0] == $0.defaults }
    }
    func conflict(for candidate: ShortcutBinding, action: ShortcutAction, replacing index: Int?) -> ShortcutAction? {
        let candidates = action == .switchWindows ? [candidate, .init(candidate.keyCode, candidate.flags.union(.maskShift))] : [candidate]
        for other in ShortcutAction.allCases {
            for (offset, existing) in (bindings[other] ?? []).enumerated() {
                if other == action && offset == index { continue }
                let occupied = other == .switchWindows ? [existing, .init(existing.keyCode, existing.flags.union(.maskShift))] : [existing]
                if candidates.contains(where: occupied.contains) { return other }
            }
        }
        return nil
    }
    static func invalidReason(_ binding: ShortcutBinding, action: ShortcutAction) -> String? {
        if binding.keyCode > 126 || [54,55,56,57,58,59,60,61,62,63].contains(binding.keyCode) {
            return tr("Choose a key with modifiers.")
        }
        if action == .switchWindows && (binding.holdFlags.isEmpty || binding.flags.contains(.maskShift)) {
            return tr("Use ⌘, ⌥ or ⌃ with a key; Shift is reserved for reverse cycling.")
        }
        if binding.holdFlags.isEmpty && functionKeysWithoutModifiers(binding) == false {
            return tr("Add ⌘, ⌥ or ⌃ so normal typing remains available.")
        }
        if binding.flags == .maskCommand && [0,1,6,7,8,9,12,13,4,46].contains(binding.keyCode) {
            return tr("This is a standard application shortcut. Choose another combination.")
        }
        if binding == .init(53, [.maskCommand, .maskAlternate]) || binding == .init(12, [.maskCommand, .maskControl]) {
            return tr("This combination is reserved by the system.")
        }
        return nil
    }
    private static func functionKeysWithoutModifiers(_ binding: ShortcutBinding) -> Bool {
        ShortcutBinding.functionKeys[binding.keyCode] != nil
    }
    static func systemWarning(_ binding: ShortcutBinding) -> String? {
        if (binding.keyCode == 48 && binding.flags.contains(.maskCommand)) ||
            (binding.keyCode == 49 && !binding.holdFlags.isEmpty) ||
            ([20,21,23].contains(binding.keyCode) && binding.flags == [.maskCommand, .maskShift]) ||
            ([123,124,125,126].contains(binding.keyCode) && binding.flags == .maskControl) ||
            (binding.flags.isEmpty && ShortcutBinding.functionKeys[binding.keyCode] != nil) {
            return tr("May conflict with macOS. When LeanMac handles this key, the system action may be replaced.")
        }
        return nil
    }
}

// Both the session event tap and UI updates run on the main run loop. This snapshot
// avoids actor hops, UserDefaults reads and blocking operations inside the event tap.

@MainActor
final class ShortcutManager: ObservableObject {
    static let shared = ShortcutManager()
    @Published var settingsMessage: String?
    @Published private(set) var configuration: ShortcutConfiguration
    private let defaults: UserDefaults
    private let publishRuntime: Bool
    static let preferencesKey = "jmac_shortcuts_v1"
    init(defaults: UserDefaults = .standard, publishRuntime: Bool = true) {
        self.defaults = defaults
        self.publishRuntime = publishRuntime
        var loaded = ShortcutConfiguration()
        if let data = defaults.data(forKey: Self.preferencesKey),
            let saved = try? JSONDecoder().decode([String: [ShortcutBinding]].self, from: data) {
            var candidate = loaded
            let oldScreenshotDefaults = [ShortcutBinding(UInt16(kVK_ANSI_1), [.maskCommand, .maskShift]), .init(118, [])]
            candidate.bindings[.screenshot] = oldScreenshotDefaults
            for action in ShortcutAction.allCases {
                if let values = saved[action.rawValue], values.allSatisfy({ ShortcutConfiguration.invalidReason($0, action: action) == nil }) {
                    candidate.bindings[action] = values
                }
            }
            if saved[ShortcutAction.restoreWindow.rawValue] == nil {
                // Upgrade the old Center aliases without resetting unrelated custom bindings.
                let co: CGEventFlags = [.maskControl, .maskAlternate]
                let oldDefaults = [8,51,117].map { ShortcutBinding(UInt16($0), co) }
                if Set(candidate.bindings[.center] ?? []) == Set(oldDefaults) {
                    candidate.bindings[.center] = ShortcutAction.center.defaults
                } else {
                    candidate.bindings[.center]?.removeAll { $0 == ShortcutBinding(51, co) }
                }
                candidate.bindings[.restoreWindow] = []
                let restore = ShortcutBinding(51, co)
                if candidate.conflict(for: restore, action: .restoreWindow, replacing: nil) == nil {
                    candidate.bindings[.restoreWindow] = [restore]
                }
            }
            let screenshotDefaults = ShortcutAction.screenshot.defaults
            var updatedScreenshot = false
            if candidate.bindings[.screenshot] == oldScreenshotDefaults, let primary = screenshotDefaults.first,
               candidate.conflict(for: primary, action: .screenshot, replacing: 0) == nil {
                candidate.bindings[.screenshot] = screenshotDefaults
                updatedScreenshot = true
            }
            let valid = ShortcutAction.allCases.allSatisfy { action in
                (candidate.bindings[action] ?? []).enumerated().allSatisfy {
                    candidate.conflict(for: $0.element, action: action, replacing: $0.offset) == nil
                }
            }
            if valid {
                loaded = candidate
                if updatedScreenshot || saved[ShortcutAction.restoreWindow.rawValue] == nil {
                    let updated = Dictionary(uniqueKeysWithValues: candidate.bindings.map { ($0.key.rawValue, $0.value) })
                    if let data = try? JSONEncoder().encode(updated) { defaults.set(data, forKey: Self.preferencesKey) }
                }
            }
        }
        configuration = loaded
        if publishRuntime { KeyboardInteractionState.shared.shortcutConfiguration = loaded }
    }
    func title(_ action: ShortcutAction) -> String {
        let values = configuration.bindings[action] ?? []
        return values.isEmpty ? tr("Disabled") : values.map(\.title).joined(separator: " / ")
    }
    func primaryTitle(_ action: ShortcutAction) -> String {
        configuration.bindings[action]?.first?.title ?? tr("Disabled")
    }
    func error(for binding: ShortcutBinding, action: ShortcutAction, index: Int?) -> String? {
        if let reason = ShortcutConfiguration.invalidReason(binding, action: action) { return reason }
        if KeyboardInteractionState.shared.cursorBrightnessEnabled && binding.cursorBrightnessDirection != nil {
            return tr("⌘F1 / ⌘F2 are used for display brightness.")
        }
        if let other = configuration.conflict(for: binding, action: action, replacing: index) {
            return tr("Already used by: \(other.title). Change or remove it first.")
        }
        return nil
    }
    @discardableResult func set(_ binding: ShortcutBinding, action: ShortcutAction, index: Int?) -> String? {
        if let error = error(for: binding, action: action, index: index) { return error }
        var list = configuration.bindings[action] ?? []
        if let index {
            guard list.indices.contains(index) else { return tr("Binding changed. Please try again.") }
            list[index] = binding
        } else { list.append(binding) }
        configuration.bindings[action] = list
        persist()
        return nil
    }
    func remove(_ action: ShortcutAction, index: Int) {
        guard configuration.bindings[action]?.indices.contains(index) == true else { return }
        configuration.bindings[action]?.remove(at: index)
        persist()
    }
    func disable(_ action: ShortcutAction) { configuration.bindings[action] = []; persist() }
    @discardableResult func restore(_ action: ShortcutAction) -> String? {
        var proposed = configuration
        proposed.bindings[action] = []
        for binding in action.defaults {
            if let other = proposed.conflict(for: binding, action: action, replacing: nil) {
                return tr("Default shortcut is in use by \(other.title).")
            }
        }
        configuration.bindings[action] = action.defaults
        persist()
        return nil
    }
    func restoreAll() { configuration = ShortcutConfiguration(); persist() }
    private func persist() {
        let saved = Dictionary(uniqueKeysWithValues: configuration.bindings.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.preferencesKey) }
        if publishRuntime {
            KeyboardInteractionState.shared.shortcutConfiguration = configuration
            NotificationCenter.default.post(name: .jmacShortcutsChanged, object: nil)
        }
    }
    func perform(_ action: ShortcutAction) {
        if let snap = action.snapAction { WindowSnapManager.shared.snapActiveWindow(snap); return }
        switch action {
        case .screenshot: ScreenshotManager.shared.startCapture()
        case .nextDisplay: WindowSnapManager.shared.moveActiveWindowToDisplay(isNext: true)
        case .previousDisplay: WindowSnapManager.shared.moveActiveWindowToDisplay(isNext: false)
        default: break
        }
    }
}
extension Notification.Name {
    static let jmacShortcutsChanged = Notification.Name("LeanMacShortcutsChanged")
}
