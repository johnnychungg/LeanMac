// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit

// MARK: - Domain tints

/// One color family per area of the app, so a tile says what it is about before it is read.
/// Each tint has a tile background, a foreground for labels, an icon color and a color for big numbers.
package enum Tint: CaseIterable, Sendable {
    case battery, cpu, memory, heat, display, cleaner, neutral

    private static func dyn(_ light: UInt32, _ dark: UInt32, _ alpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
        })
    }

    package var background: Color {
        switch self {
        case .battery: return Self.dyn(0xD6F2E1, 0x143323)
        case .cpu: return Self.dyn(0xDCE8FB, 0x15233D)
        case .memory: return Self.dyn(0xE9E1FA, 0x2A1F3D)
        case .heat: return Self.dyn(0xFCE5D3, 0x3A2414)
        case .display: return Self.dyn(0xD5F3F7, 0x0F2E33)
        case .cleaner: return Self.dyn(0xFBF0CF, 0x33290F)
        case .neutral: return Pal.card
        }
    }

    package var foreground: Color {
        switch self {
        case .battery: return Self.dyn(0x14532D, 0xA7F3D0)
        case .cpu: return Self.dyn(0x1E3A8A, 0xBFDBFE)
        case .memory: return Self.dyn(0x4C1D95, 0xDDD6FE)
        case .heat: return Self.dyn(0x7C2D12, 0xFED7AA)
        case .display: return Self.dyn(0x164E63, 0xA5F3FC)
        case .cleaner: return Self.dyn(0x713F12, 0xFDE68A)
        case .neutral: return Pal.ink2
        }
    }

    package var icon: Color {
        switch self {
        case .battery: return Self.dyn(0x15803D, 0x6EE7A8)
        case .cpu: return Self.dyn(0x1D4ED8, 0x93C5FD)
        case .memory: return Self.dyn(0x6D28D9, 0xC4B5FD)
        case .heat: return Self.dyn(0xC2410C, 0xFDBA74)
        case .display: return Self.dyn(0x0E7490, 0x67E8F9)
        case .cleaner: return Self.dyn(0xB45309, 0xFCD34D)
        case .neutral: return Pal.ink
        }
    }

    package var number: Color {
        switch self {
        case .battery: return Self.dyn(0x052E16, 0xF1F3F6)
        case .cpu: return Self.dyn(0x172554, 0xF1F3F6)
        case .memory: return Self.dyn(0x2E1065, 0xF1F3F6)
        case .heat: return Self.dyn(0x431407, 0xF1F3F6)
        case .display: return Self.dyn(0x083344, 0xF1F3F6)
        case .cleaner: return Self.dyn(0x422006, 0xF1F3F6)
        case .neutral: return Pal.ink
        }
    }

    /// Small icon tile background: the tint's tile color, or a neutral gray for `neutral`.
    package var iconBackground: Color {
        self == .neutral ? Pal.card2 : background
    }
}

private struct JTintKey: EnvironmentKey {
    static let defaultValue: Tint? = nil
}

extension EnvironmentValues {
    /// The tint of the tile a view sits in, if any. Icons, numbers and secondary text pick it up.
    package var jTint: Tint? {
        get { self[JTintKey.self] }
        set { self[JTintKey.self] = newValue }
    }
}

// MARK: - Tiles

package enum Bento {
    /// Corner radius of every tile.
    package static let radius: CGFloat = 20
    /// Inner padding of every tile.
    package static let padding: CGFloat = 14
    /// Gap between tiles.
    package static let gap: CGFloat = 10
}

extension View {
    /// A tinted tile: the area's color as background, its foreground for text.
    package func bentoTile(_ tint: Tint, padding: CGFloat = Bento.padding) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(tint.foreground)
            .background(RoundedRectangle(cornerRadius: Bento.radius, style: .continuous).fill(tint.background))
            .environment(\.jTint, tint)
    }
}

/// Secondary text that follows the tile's tint, or the neutral secondary ink outside tinted tiles.
package struct JSubtext: View {
    private let text: String
    @Environment(\.jTint) private var tint

    package init(_ text: String) { self.text = text }

    package var body: some View {
        Text(text).jFont(12).foregroundStyle(tint?.foreground ?? Pal.ink3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A tile caption: small icon in the tint color plus a label.
package struct JTileLabel: View {
    private let title: String
    private let icon: String
    @Environment(\.jTint) private var tint

    package init(_ title: String, icon: String) {
        self.title = title
        self.icon = icon
    }

    package var body: some View {
        HStack(spacing: 6) {
            LeanIcon(icon, size: 15).foregroundStyle(tint?.icon ?? Pal.ink2)
            Text(title).jFont(12, weight: .medium).foregroundStyle(tint?.foreground ?? Pal.ink2).lineLimit(1)
        }
    }
}

// MARK: - Big numbers

private struct JNumberModifier: ViewModifier {
    let size: CGFloat
    @Environment(\.jTextDelta) private var delta
    @Environment(\.jTint) private var tint

    func body(content: Content) -> some View {
        // Big numbers scale proportionally with the text size instead of by a fixed point.
        content
            .font(.system(size: size * (1 + delta * 0.08), weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(tint?.number ?? Pal.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

extension View {
    /// Display numbers (percentages, temperatures, sizes): rounded, tabular, colored by the tile's tint.
    package func jNumber(_ size: CGFloat) -> some View {
        modifier(JNumberModifier(size: size))
    }
}

/// A number with a smaller unit, for example "80" + "%".
package struct JValue: View {
    private let value: String
    private let unit: String
    private let size: CGFloat

    package init(_ value: String, unit: String = "", size: CGFloat = 30) {
        self.value = value
        self.unit = unit
        self.size = size
    }

    /// Builds the value from a formatted reading such as "23 %" or "1850 rpm": the last word becomes the unit.
    package init(reading: String, size: CGFloat = 30) {
        let trimmed = reading.trimmingCharacters(in: .whitespaces)
        if let space = trimmed.lastIndex(where: { $0.isWhitespace }) {
            self.init(String(trimmed[..<space]), unit: String(trimmed[trimmed.index(after: space)...]), size: size)
        } else if trimmed.hasSuffix("%") && trimmed.count > 1 {
            self.init(String(trimmed.dropLast()), unit: "%", size: size)
        } else {
            self.init(trimmed, size: size)
        }
    }

    package var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(value).jNumber(size)
            if !unit.isEmpty { Text(unit).jNumber(size * 0.45) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A thin progress bar in the tile's icon color.
package struct JBar: View {
    private let fraction: Double
    @Environment(\.jTint) private var tint

    package init(_ fraction: Double) { self.fraction = min(max(fraction, 0), 1) }

    package var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill((tint?.foreground ?? Pal.ink).opacity(0.18))
                Capsule().fill(tint?.icon ?? Pal.accent).frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

// MARK: - Motion

extension Animation {
    /// The app's spring: quick, with a small overshoot.
    package static let jSpring = Animation.spring(response: 0.38, dampingFraction: 0.74)
}

/// Spring when motion is allowed, a short fade when the user turned on Reduce motion.
package func jMotion(_ reduceMotion: Bool) -> Animation {
    reduceMotion ? .easeInOut(duration: 0.18) : .jSpring
}

/// A section caption above a group of tiles.
package struct JSectionTitle: View {
    private let text: String
    package init(_ text: String) { self.text = text }
    package var body: some View {
        Text(text).jFont(12, weight: .semibold).foregroundStyle(Pal.ink3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6).padding(.leading, 4)
    }
}

/// Press feedback for tiles that are buttons: a small shrink while pressed.
package struct BentoPressStyle: ButtonStyle {
    package init() {}
    package func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
