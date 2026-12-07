// SPDX-License-Identifier: GPL-3.0-only
import Testing
import Foundation
import AppKit
import SwiftUI
import LeanDomain
import LeanDesignSystem
import LeanTestSupport
@testable import LeanFeatures

/// Renders every popover screen to PNG files for visual review, in light and dark and at each text size.
/// Opt-in: runs only when LEANMAC_SNAPSHOT_DIR names an output folder. Battery data comes from fakes,
/// so nothing touches the SMC or the helper.
@MainActor
@Suite("UI snapshots", .serialized, .enabled(if: ProcessInfo.processInfo.environment["LEANMAC_SNAPSHOT_DIR"] != nil))
struct UISnapshotTests {
    private struct Screen {
        let name: String
        let tab: Int
        var hardware = 0
        var tools = 0
        var cleaner = 0
        var settings = false
    }

    private let screens: [Screen] = [
        Screen(name: "overview", tab: 0),
        Screen(name: "hw-battery", tab: 1, hardware: 0),
        Screen(name: "hw-displays", tab: 1, hardware: 1),
        Screen(name: "hw-monitor", tab: 1, hardware: 2),
        Screen(name: "tools-utilities", tab: 2, tools: 0),
        Screen(name: "tools-startup", tab: 2, tools: 1),
        Screen(name: "tools-processes", tab: 2, tools: 2),
        Screen(name: "cleaner-junk", tab: 3, cleaner: 0),
        Screen(name: "cleaner-uninstall", tab: 3, cleaner: 1),
        Screen(name: "cleaner-large", tab: 3, cleaner: 2),
        Screen(name: "settings", tab: 0, settings: true),
    ]

    private func installFakeBattery() {
        var s = BatterySnapshot()
        s.currentCapacity = 80
        s.maxCapacity = 100
        s.designCapacity = 5000
        s.nominalChargeCapacity = 4600
        s.isExternalConnected = true
        s.voltage = 12.4
        s.cycleCount = 214
        BatteryServices.current = .fake(reader: FakeBatteryReader(.snapshot(s)))
    }

    private func render(_ screen: Screen, dark: Bool, size: TextSize, height: CGFloat, to dir: URL) throws {
        let ui = UIState.shared
        ui.settingsOpen = screen.settings
        ui.selectedMainTab = screen.tab
        ui.hardwareSub = screen.hardware
        ui.toolsSub = screen.tools
        SystemCleanerManager.shared.selectedSection = screen.cleaner
        TextSizeStore.shared.size = size

        let host = NSHostingView(rootView: MainView(displayManager: DisplayManager.shared, height: height)
            .environment(\.colorScheme, dark ? .dark : .light))
        host.frame = NSRect(x: 0, y: 0, width: PopoverSize.width, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.appearance = window.appearance
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        (window.appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
        }
        let sizeName = ["small", "default", "large"][size.rawValue + 1]
        let file = dir.appendingPathComponent("\(screen.name)-\(dark ? "dark" : "light")-\(sizeName).png")
        try rep.representation(using: .png, properties: [:])?.write(to: file)
        window.contentView = nil
    }

    @Test func renderAllScreens() throws {
        _ = NSApplication.shared
        installFakeBattery()
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LEANMAC_SNAPSHOT_DIR"]!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let only = ProcessInfo.processInfo.environment["LEANMAC_SNAPSHOT_ONLY"]
        // Tall canvas so a long screen shows all of its content in one image.
        let height = CGFloat(Double(ProcessInfo.processInfo.environment["LEANMAC_SNAPSHOT_HEIGHT"] ?? "") ?? 1400)
        for screen in screens where only == nil || screen.name.hasPrefix(only!) {
            for dark in [true, false] {
                try render(screen, dark: dark, size: .standard, height: height, to: dir)
            }
        }
        if only == nil || only == "sizes" {
            for size in [TextSize.small, .large] {
                try render(screens[0], dark: true, size: size, height: 720, to: dir)
                try render(screens[1], dark: false, size: size, height: height, to: dir)
            }
        }
        TextSizeStore.shared.size = .standard
    }
}
