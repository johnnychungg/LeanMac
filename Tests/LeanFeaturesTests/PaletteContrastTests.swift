// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI
import Testing
import LeanDesignSystem

/// Text must stay readable on every tile, also where the background glow is brightest.
@MainActor
@Suite("Palette contrast")
struct PaletteContrastTests {
    private typealias RGBA = (r: Double, g: Double, b: Double, a: Double)

    private func resolve(_ color: Color, dark: Bool) -> RGBA {
        var result: RGBA = (0, 0, 0, 0)
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            let c = NSColor(color).usingColorSpace(.sRGB)!
            result = (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
        }
        return result
    }

    private func over(_ top: RGBA, _ bottom: RGBA) -> RGBA {
        func mix(_ t: Double, _ b: Double) -> Double { t * top.a + b * (1 - top.a) }
        return (mix(top.r, bottom.r), mix(top.g, bottom.g), mix(top.b, bottom.b), 1)
    }

    private func luminance(_ c: RGBA) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }

    private func contrast(_ text: Color, on surface: RGBA, dark: Bool) -> Double {
        let (a, b) = (luminance(resolve(text, dark: dark)), luminance(surface))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test(arguments: [true, false]) func textIsReadableOnTiles(dark: Bool) {
        // The first tile starts about 60pt below the top edge, where the glow has faded by a fifth of its strength.
        var glow = resolve(Pal.glow, dark: dark)
        glow.a = 0.82
        let base = resolve(Pal.bg, dark: dark)
        for background in [base, over(glow, base)] {
            let tile = over(resolve(Pal.card, dark: dark), background)
            for ink in [Pal.ink, Pal.ink2, Pal.ink3, Pal.accent, Pal.warn, Pal.danger, Pal.ok] {
                #expect(contrast(ink, on: tile, dark: dark) >= 4.5)
            }
        }
    }

    @Test(arguments: [true, false]) func alertTilesAndPillsAreReadable(dark: Bool) {
        for tone in TileTone.allCases where tone != .normal {
            #expect(contrast(tone.label, on: resolve(tone.background, dark: dark), dark: dark) >= 4.5)
        }
        #expect(contrast(Pal.buttonInk, on: resolve(Pal.button, dark: dark), dark: dark) >= 4.5)
    }

    @Test(arguments: [true, false]) func christmasColorsAreReadable(dark: Bool) {
        for ink in [Pal.ink, Pal.ink2, Pal.ink3, Pal.accent, Pal.warn, Pal.danger, Pal.ok] {
            #expect(contrast(ink, on: resolve(Festive.tile, dark: dark), dark: dark) >= 4.5)
        }
        // Section titles and the header sit directly on the background.
        for surface in [Festive.bg, Festive.glow] {
            for ink in [Pal.ink, Pal.ink2, Pal.ink3] { #expect(contrast(ink, on: resolve(surface, dark: dark), dark: dark) >= 4.5) }
        }
        #expect(contrast(Festive.headerInk, on: resolve(Festive.header, dark: dark), dark: dark) >= 4.5)
        #expect(contrast(Festive.pillInk, on: resolve(Festive.pill, dark: dark), dark: dark) >= 4.5)
    }

    @Test func lightTilesAreNotPureWhite() {
        let tile = over(resolve(Pal.card, dark: false), resolve(Pal.bg, dark: false))
        #expect(luminance(tile) < 0.95)
    }
}
