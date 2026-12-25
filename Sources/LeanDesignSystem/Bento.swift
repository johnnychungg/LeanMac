// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import LeanDomain
import AppKit

// MARK: - Tile tones

/// What a tile's color says. Tiles are neutral glass; amber, orange and red appear only when a reading is abnormal.
package enum TileTone: CaseIterable, Sendable {
    case normal, warn, elevated, danger

    package var background: Color {
        switch self {
        case .normal: return Pal.card
        case .warn: return Pal.warnBg
        case .elevated: return Pal.orangeBg
        case .danger: return Pal.dangerBg
        }
    }

    /// Alert text color, or nil when the tile uses the normal inks.
    private var alert: Color? {
        switch self {
        case .normal: return nil
        case .warn: return Pal.warn
        case .elevated: return Pal.orange
        case .danger: return Pal.danger
        }
    }

    /// Tile captions and their icons.
    package var label: Color { alert ?? Pal.ink2 }
    /// Secondary text.
    package var secondary: Color { alert ?? Pal.ink3 }
    /// Chart lines, rings and bars.
    package var graph: Color { alert ?? Pal.graph }
}

private struct JToneKey: EnvironmentKey {
    static let defaultValue: TileTone = .normal
}

extension EnvironmentValues {
    /// The tone of the tile a view sits in. Labels and charts pick it up.
    package var jTone: TileTone {
        get { self[JToneKey.self] }
        set { self[JToneKey.self] = newValue }
    }
}

/// The popover background: the base color with a soft green glow from the top left corner.
/// Its size is fixed so the glow does not move when the popover height changes.
package struct AuroraBackground: View {
    private let season: SeasonalTheme?
    private let scenery: Bool

    /// `scenery` allows the season to draw behind the tab bar at the bottom.
    package init(season: SeasonalTheme? = nil, scenery: Bool = true) {
        self.season = season
        self.scenery = scenery
    }

    package var body: some View {
        Pal.bg.overlay(alignment: .topLeading) {
            EllipticalGradient(colors: [Pal.glow, Pal.bg], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                .frame(width: 720, height: 648)
                .offset(x: -280, y: -324)
        }
        .overlay { if season == .christmas { ChristmasBackdrop(scenery: scenery) } }
        .clipped()
        .accessibilityHidden(true)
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
    /// A glass tile that turns amber, orange or red with `tone`.
    package func bentoTile(_ tone: TileTone = .normal, padding: CGFloat = Bento.padding) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(tone.label)
            .background(TileSurface(tone))
            .environment(\.jTone, tone)
    }
}

/// Secondary text that follows the tile's tone.
package struct JSubtext: View {
    private let text: String
    @Environment(\.jTone) private var tone

    package init(_ text: String) { self.text = text }

    package var body: some View {
        Text(text).jFont(12).foregroundStyle(tone.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A tile caption: small icon plus a label in the same color.
package struct JTileLabel: View {
    private let title: String
    private let icon: String
    @Environment(\.jTone) private var tone

    package init(_ title: String, icon: String) {
        self.title = title
        self.icon = icon
    }

    package var body: some View {
        HStack(spacing: 6) {
            LeanIcon(icon, size: 15).foregroundStyle(tone.label)
            Text(title).jFont(12, weight: .medium).foregroundStyle(tone.label).lineLimit(1)
        }
    }
}

// MARK: - Big numbers

private struct JNumberModifier: ViewModifier {
    let size: CGFloat
    @Environment(\.jTextDelta) private var delta

    func body(content: Content) -> some View {
        // Big numbers scale proportionally with the text size instead of by a fixed point.
        content
            .font(.system(size: size * (1 + delta * 0.08), weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Pal.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

extension View {
    /// Display numbers (percentages, temperatures, sizes): rounded and tabular.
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

/// A thin progress bar in the tile's chart color.
package struct JBar: View {
    private let fraction: Double
    @Environment(\.jTone) private var tone

    package init(_ fraction: Double) { self.fraction = min(max(fraction, 0), 1) }

    package var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Pal.ink.opacity(0.16))
                Capsule().fill(tone.graph).frame(width: geo.size.width * fraction)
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
