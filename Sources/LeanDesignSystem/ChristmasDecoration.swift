// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit
import LeanDomain

// MARK: - Season in the environment

private struct SeasonKey: EnvironmentKey {
    static let defaultValue: SeasonalTheme? = nil
}

extension EnvironmentValues {
    /// The seasonal look of the popover, or nil for the default one. Tiles and selected pills pick it up.
    package var season: SeasonalTheme? {
        get { self[SeasonKey.self] }
        set { self[SeasonKey.self] = newValue }
    }
}

// MARK: - Palette

/// Christmas colors: pine green tiles with gold trim in a red room; in light mode cream tiles on snow under a red header. Readings keep the colors of `Pal`, so an abnormal value
/// still stands out: alert tiles keep their own amber, orange or red surface instead of the pine green one.
package enum Festive {
    private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        func rgb(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? rgb(dark) : rgb(light)
        })
    }

    package static let bg        = dyn(0xD9E8EE, 0x4A0D16)
    package static let glow      = dyn(0xE8F2F5, 0x8A1824)
    package static let tile      = dyn(0xFFF8EE, 0x10352A)
    package static let pill      = dyn(0xB3202B, 0xC4262F)
    package static let pillInk   = Color.white
    /// The band behind the header in light mode; dark mode is red all over.
    package static let header    = dyn(0xB3202B, 0x8A1824)
    package static let headerInk = Color.white
    /// Tile and tab bar outline.
    package static let trim      = dyn(0x2F7F57, 0xE3B85A)
    static let gold      = dyn(0xE0AC45, 0xE3B85A)
    static let snow      = dyn(0xFFFFFF, 0xF4F8FC)
    static let snowShade = dyn(0xB9D0DF, 0xB4C9DA)
    static let flake     = dyn(0xFFFFFF, 0xFFFFFF)
    static let pine      = dyn(0x1F7A4C, 0x1E6B45)
    static let pineDark  = dyn(0x14573A, 0x114A31)
    static let red       = dyn(0xD0303A, 0xDC3540)
    static let trunk     = dyn(0x7A4A2B, 0x6B4026)
}

// MARK: - Surfaces

/// The background of every tile: glass by default; pine green (cream in light mode) with gold trim and a snow cap at Christmas.
package struct TileSurface: View {
    private let tone: TileTone
    private let radius: CGFloat
    @Environment(\.season) private var season

    package init(_ tone: TileTone = .normal, radius: CGFloat = Bento.radius) {
        self.tone = tone
        self.radius = radius
    }

    package var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if season == .christmas {
            shape.fill(tone == .normal ? Festive.tile : tone.background)
                .overlay { SnowCap().fill(Festive.snowShade).offset(y: 1.5).clipShape(shape) }
                .overlay { SnowCap().fill(Festive.snow).clipShape(shape) }
                .overlay { shape.strokeBorder(tone == .normal ? Festive.trim.opacity(0.75) : tone.label, lineWidth: tone == .normal ? 1 : 2) }
        } else {
            shape.fill(tone.background)
        }
    }
}

/// The selected item of a segmented control or tab bar.
package struct PillSurface: View {
    @Environment(\.season) private var season
    package init() {}
    package var body: some View { Capsule().fill(season == .christmas ? Festive.pill : Pal.button) }
}

/// Snow lying on the top edge of a tile. It stays within the tile's padding, so it never touches the text.
private struct SnowCap: Shape {
    func path(in rect: CGRect) -> Path {
        let depths: [CGFloat] = [8, 5, 9, 6, 7.5, 4.5, 8.5, 5.5]
        let count = max(3, Int((rect.width / 26).rounded()))
        let step = rect.width / CGFloat(count)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + 8))
        for index in 0..<count {
            let x = rect.minX + CGFloat(index) * step
            let depth = depths[index % depths.count]
            path.addQuadCurve(to: CGPoint(x: x + step, y: rect.minY + (index == count - 1 ? 8 : 2.5)),
                              control: CGPoint(x: x + step / 2, y: rect.minY + depth * 1.1))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Backdrop

/// The scene behind the popover content. Static on purpose: no timer, no redraw, no battery cost.
struct ChristmasBackdrop: View {
    /// Draws the snowy ground behind the tab bar. Off in Settings, where text scrolls down to the bottom edge.
    let scenery: Bool
    @Environment(\.colorScheme) private var colorScheme

    /// The header ends here and the first tile or tab bar begins.
    private static let headerHeight: CGFloat = 60
    /// The logo and the title; no flake is drawn behind them.
    private static let titleArea = CGRect(x: 10, y: 12, width: 125, height: 40)
    private static let bulbs = [Festive.red, Color(.sRGB, red: 1, green: 0.80, blue: 0.30), Color(.sRGB, red: 0.45, green: 0.78, blue: 1), .white]

    var body: some View {
        ZStack {
            Festive.bg
            RadialGradient(colors: [Festive.glow, Festive.bg], center: .top, startRadius: 0, endRadius: 420)
            Canvas { context, size in
                if colorScheme == .light { drawHeaderBand(in: context, width: size.width) }
                drawSnowfall(in: context, width: size.width)
                if scenery { drawScenery(in: context, size: size) }
                drawGarland(in: context, width: size.width)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    /// A red band with a snowy lower edge.
    private func drawHeaderBand(in context: GraphicsContext, width: CGFloat) {
        func band(_ depth: CGFloat) -> Path {
            var path = Path()
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: 0, y: depth))
            let waves = 9
            let step = width / CGFloat(waves)
            for index in 0..<waves {
                let x = CGFloat(index) * step
                path.addQuadCurve(to: CGPoint(x: x + step, y: depth), control: CGPoint(x: x + step / 2, y: depth - 7))
            }
            path.addLine(to: CGPoint(x: width, y: 0))
            path.closeSubpath()
            return path
        }
        context.fill(band(Self.headerHeight), with: .color(Festive.snow))
        context.fill(band(Self.headerHeight - 4), with: .color(Festive.header))
    }

    /// Positions come from the index (a low-discrepancy sequence), so flakes never jump when the view redraws.
    private func drawSnowfall(in context: GraphicsContext, width: CGFloat) {
        func fraction(_ value: Double) -> Double { value - value.rounded(.down) }
        for index in 1...40 {
            let n = Double(index)
            let center = CGPoint(x: fraction(n * 0.7548777) * width, y: 14 + fraction(n * 0.5698403) * (Self.headerHeight - 18))
            if Self.titleArea.contains(center) || center.x > width - 58 || (colorScheme == .light && center.y > 46) { continue }
            if index.isMultiple(of: 3) {
                let radius = 3 + 2 * fraction(n * 0.3819660)
                var star = Path()
                for arm in 0..<3 {
                    let angle = Double(arm) * .pi / 3 + n
                    let (dx, dy) = (cos(angle) * radius, sin(angle) * radius)
                    star.move(to: CGPoint(x: center.x - dx, y: center.y - dy))
                    star.addLine(to: CGPoint(x: center.x + dx, y: center.y + dy))
                }
                context.stroke(star, with: .color(Festive.flake.opacity(0.9)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            } else {
                context.fill(circle(center.x, center.y, 0.8 + fraction(n * 0.3819660)), with: .color(Festive.flake.opacity(0.75)))
            }
        }
    }

    /// A pine garland along the top edge with light bulbs.
    private func drawGarland(in context: GraphicsContext, width: CGFloat) {
        let spans = 5, sag: CGFloat = 4
        let span = width / CGFloat(spans)
        func y(_ x: CGFloat) -> CGFloat {
            let t = (x / span).truncatingRemainder(dividingBy: 1)
            return 1 + sag * 4 * t * (1 - t)
        }
        for (color, length, shift) in [(Festive.pineDark, CGFloat(5), CGFloat(0)), (Festive.pine, 3.5, 1.2)] {
            var needles = Path()
            var x: CGFloat = shift, up = false
            while x < width {
                needles.move(to: CGPoint(x: x, y: y(x)))
                needles.addLine(to: CGPoint(x: x + 2.5, y: y(x) + (up ? -length : length)))
                x += 1.3
                up.toggle()
            }
            context.stroke(needles, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        for index in 0..<(spans * 4) {
            let x = (CGFloat(index) + 0.5) * span / 4
            let color = Self.bulbs[index % Self.bulbs.count]
            context.fill(circle(x, y(x) + 2, 5.5), with: .color(color.opacity(0.28)))
            context.fill(circle(x, y(x) + 2, 2.6), with: .color(color))
        }
    }

    // MARK: Ground, trees and presents

    private func drawScenery(in context: GraphicsContext, size: CGSize) {
        let (w, h) = (size.width, size.height)
        drawTree(in: context, x: 82, base: h - 26, height: 40, decorated: false)
        drawTree(in: context, x: w - 84, base: h - 28, height: 36, decorated: false)

        var back = Path()
        back.move(to: CGPoint(x: 0, y: h - 30))
        back.addCurve(to: CGPoint(x: w, y: h - 32), control1: CGPoint(x: w * 0.3, y: h - 50), control2: CGPoint(x: w * 0.65, y: h - 14))
        back.addLine(to: CGPoint(x: w, y: h)); back.addLine(to: CGPoint(x: 0, y: h)); back.closeSubpath()
        context.fill(back, with: .color(Festive.snowShade))

        drawTree(in: context, x: 32, base: h - 14, height: 50, decorated: true)
        drawPresent(in: context, x: w - 58, base: h - 14, width: 22, height: 18, box: Festive.red, ribbon: Festive.gold)
        drawPresent(in: context, x: w - 34, base: h - 12, width: 24, height: 27, box: Festive.pine, ribbon: Festive.red)

        var front = Path()
        front.move(to: CGPoint(x: 0, y: h - 17))
        front.addCurve(to: CGPoint(x: w, y: h - 15), control1: CGPoint(x: w * 0.28, y: h - 8), control2: CGPoint(x: w * 0.6, y: h - 28))
        front.addLine(to: CGPoint(x: w, y: h)); front.addLine(to: CGPoint(x: 0, y: h)); front.closeSubpath()
        context.fill(front, with: .color(Festive.snow))
    }

    private func drawTree(in context: GraphicsContext, x: CGFloat, base: CGFloat, height: CGFloat, decorated: Bool) {
        context.fill(Path(CGRect(x: x - height * 0.05, y: base - height * 0.12, width: height * 0.10, height: height * 0.16)), with: .color(Festive.trunk))
        // Three tiers from the bottom up; each has a darker right half and snow on its tip.
        for (bottom, top, half) in [(0.10, 0.52, 0.36), (0.34, 0.76, 0.28), (0.58, 0.98, 0.20)] as [(CGFloat, CGFloat, CGFloat)] {
            let (yb, yt, dx) = (base - bottom * height, base - top * height, half * height)
            func triangle(_ x0: CGFloat, _ x1: CGFloat, _ scale: CGFloat) -> Path {
                var p = Path()
                let y = yt + (yb - yt) * scale
                p.move(to: CGPoint(x: x, y: yt))
                p.addLine(to: CGPoint(x: x + x1 * scale, y: y))
                p.addQuadCurve(to: CGPoint(x: x + x0 * scale, y: y), control: CGPoint(x: x + (x0 + x1) / 2 * scale, y: y + 3))
                p.closeSubpath()
                return p
            }
            context.fill(triangle(-dx, dx, 1), with: .color(Festive.pine))
            context.fill(triangle(0, dx, 1), with: .color(Festive.pineDark))
            context.fill(triangle(-dx, dx, 0.34), with: .color(Festive.snow))
        }
        guard decorated else { return }
        let baubles: [(CGFloat, CGFloat)] = [(-0.20, 0.17), (0.02, 0.21), (0.21, 0.16), (-0.12, 0.40), (0.12, 0.42), (-0.03, 0.62), (0.08, 0.66)]
        for (index, bauble) in baubles.enumerated() {
            context.fill(circle(x + bauble.0 * height, base - bauble.1 * height, 2.3), with: .color(Self.bulbs[index % 3]))
        }
        var star = Path()
        for point in 0..<10 {
            let angle = Double(point) * .pi / 5 - .pi / 2
            let r: CGFloat = point.isMultiple(of: 2) ? 6 : 2.6
            let p = CGPoint(x: x + cos(angle) * r, y: base - height * 1.0 + sin(angle) * r)
            if point == 0 { star.move(to: p) } else { star.addLine(to: p) }
        }
        star.closeSubpath()
        context.fill(star, with: .color(Self.bulbs[1]))
    }

    private func drawPresent(in context: GraphicsContext, x: CGFloat, base: CGFloat, width: CGFloat, height: CGFloat, box: Color, ribbon: Color) {
        let top = base - height
        context.fill(Path(CGRect(x: x, y: top, width: width, height: height)), with: .color(box))
        context.fill(Path(CGRect(x: x, y: top + 5, width: width, height: 1)), with: .color(.black.opacity(0.2)))
        context.fill(Path(roundedRect: CGRect(x: x - 1.5, y: top, width: width + 3, height: 5), cornerRadius: 1), with: .color(box))
        context.fill(Path(CGRect(x: x + width / 2 - 2, y: top, width: 4, height: height)), with: .color(ribbon))
        for side in [-1, 1] as [CGFloat] {
            context.stroke(Path(ellipseIn: CGRect(x: x + width / 2 + (side < 0 ? -7 : 0), y: top - 5, width: 7, height: 5)), with: .color(ribbon), lineWidth: 1.8)
        }
    }
}

/// A small Santa hat for the top of the logo's letter L.
package struct SantaHat: View {
    package init() {}
    package var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            var cone = Path()
            cone.move(to: CGPoint(x: 0.12 * w, y: 0.74 * h))
            cone.addQuadCurve(to: CGPoint(x: 0.86 * w, y: 0.34 * h), control: CGPoint(x: 0.34 * w, y: -0.22 * h))
            cone.addQuadCurve(to: CGPoint(x: 0.76 * w, y: 0.74 * h), control: CGPoint(x: 0.66 * w, y: 0.36 * h))
            cone.closeSubpath()
            context.fill(cone, with: .color(Festive.red))
            // The outline keeps the white trim visible on the light background.
            func trim(_ path: Path) {
                context.fill(path, with: .color(.white))
                context.stroke(path, with: .color(.black.opacity(0.18)), lineWidth: 0.5)
            }
            trim(Path(roundedRect: CGRect(x: 0.04 * w, y: 0.68 * h, width: 0.80 * w, height: 0.26 * h), cornerRadius: 0.13 * h))
            trim(Path(ellipseIn: CGRect(x: 0.74 * w, y: 0.26 * h, width: 0.24 * w, height: 0.24 * w)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
