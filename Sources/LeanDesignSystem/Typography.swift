// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Combine

/// One type scale for the whole popover and its windows, plus the user's text-size preference.
///
/// Steps (pt): 11 caption, 12 secondary text, 13 row titles and body, 15 page and section titles, larger sizes for numbers.
/// Nothing below 11 at the default size: smaller sizes are lifted to 11 by `JType.normalized`.
package enum JType {
    package static let caption: CGFloat = 11
    package static let secondary: CGFloat = 12
    package static let body: CGFloat = 13
    package static let title: CGFloat = 15

    /// Snaps a requested size onto the scale: below 11 becomes 11, 14 becomes 15. Sizes from 15 up are kept.
    package static func normalized(_ size: CGFloat) -> CGFloat {
        if size < caption { return caption }
        if size > body && size < title { return title }
        return size
    }

    /// Final size for a requested size and the user's delta, never below 10.
    package static func resolved(_ size: CGFloat, delta: CGFloat) -> CGFloat {
        max(10, normalized(size) + delta)
    }
}

/// The user's text-size choice. Small and Large move every step by one point.
package enum TextSize: Int, CaseIterable, Identifiable, Sendable {
    case small = -1
    case standard = 0
    case large = 1

    package var id: Int { rawValue }
    package var delta: CGFloat { CGFloat(rawValue) }
}

@MainActor
package final class TextSizeStore: ObservableObject {
    package static let shared = TextSizeStore()
    private static let key = "ui_text_size"

    @Published package var size: TextSize {
        didSet { UserDefaults.standard.set(size.rawValue, forKey: Self.key) }
    }

    private init() {
        size = TextSize(rawValue: UserDefaults.standard.integer(forKey: Self.key)) ?? .standard
    }
}

private struct JTextDeltaKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Points added to every `jFont` size below this view (see `TextSize`).
    package var jTextDelta: CGFloat {
        get { self[JTextDeltaKey.self] }
        set { self[JTextDeltaKey.self] = newValue }
    }
}

private struct JFontModifier: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    @Environment(\.jTextDelta) private var delta

    func body(content: Content) -> some View {
        content.font(.system(size: JType.resolved(size, delta: delta), weight: weight, design: design))
    }
}

/// Injects the user's text size. Apply once at the root of each window.
private struct JTextSizeRoot: ViewModifier {
    @ObservedObject private var store = TextSizeStore.shared

    func body(content: Content) -> some View {
        // Text without its own jFont (plain labels, buttons, menus) follows the body size too.
        content
            .font(.system(size: JType.resolved(JType.body, delta: store.size.delta)))
            .environment(\.jTextDelta, store.size.delta)
    }
}

extension View {
    /// The app's font: snapped to the type scale and adjusted by the user's text size.
    package func jFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(JFontModifier(size: size, weight: weight, design: design))
    }

    /// Makes `jFont` below this view follow the user's text size.
    package func jTextSizeRoot() -> some View {
        modifier(JTextSizeRoot())
    }
}
