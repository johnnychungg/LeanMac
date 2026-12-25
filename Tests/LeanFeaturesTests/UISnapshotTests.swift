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

    /// The default look whatever the date, unless LEANMAC_SNAPSHOT_SEASON=christmas.
    private let season: SeasonalTheme? = ProcessInfo.processInfo.environment["LEANMAC_SNAPSHOT_SEASON"] == "christmas" ? .christmas : nil

    private let smc = FakeSMC()

    private func setFan(rpm: Float) {
        func bytes(_ value: Float) -> [UInt8] { withUnsafeBytes(of: value.bitPattern.littleEndian) { Array($0) } }
        smc.set("FNum", [1])
        for (key, value) in [("F0Ac", rpm), ("F0Tg", rpm), ("F0Mn", 1200), ("F0Mx", 5800)] { smc.set(key, bytes(value)) }
    }

    private func installFakeBattery() {
        var s = BatterySnapshot()
        s.currentCapacity = 80
        s.maxCapacity = 100
        s.designCapacity = 5000
        s.nominalChargeCapacity = 4600
        s.fullChargeCapacity = 4520
        s.designCycleCount = 1000
        s.isExternalConnected = true
        s.voltage = 12.4
        s.cycleCount = 214
        BatteryServices.current = .fake(reader: FakeBatteryReader(.snapshot(s)), smc: smc, healthReader: FakeBatteryHealthReader(94, dailyAverage: 4550))
    }

    /// Scripted CPU, GPU and memory readings; the last value repeats.
    private final class ScriptedSystem: SystemSampling {
        let cpu: [Double], ram: [Int], gpu: [Double], level: MemoryPressure
        private var step = 0
        private var ticks = (active: UInt32(0), idle: UInt32(0))
        init(cpu: [Double], ram: [Int], gpu: [Double], level: MemoryPressure) {
            (self.cpu, self.ram, self.gpu, self.level) = (cpu, ram, gpu, level)
        }
        func advance() { step += 1 }
        private func value<T>(_ list: [T]) -> T { list[min(step, list.count - 1)] }
        func coreTicks() -> [SystemCoreTicks]? {
            ticks.active += UInt32(value(cpu) * 10); ticks.idle += UInt32((100 - value(cpu)) * 10)
            return [SystemCoreTicks(user: ticks.active, sys: 0, idle: ticks.idle, nice: 0)]
        }
        func memory() -> MemoryStats? { nil }
        func memoryPressure() -> MemoryPressureSample? { MemoryPressureSample(level: level, availablePercent: 100 - value(ram)) }
        func gpuUtilization() -> Double? { value(gpu) }
    }

    private struct FixedThermal: ThermalSampling {
        let celsius: Double
        func smcTemperatures() -> SMCTemperatures {
            ([SensorReading(name: "Tp01", displayName: "CPU 1", temp: celsius, category: "CPU")],
             [SensorReading(name: "Tg01", displayName: "GPU 1", temp: celsius - 1, category: "GPU")], [], 30, 34, celsius)
        }
        func hidTemperatures() -> HIDTemperatures { (0, 0, 0, 0, 0, 0, []) }
        func hardwareName() -> String? { "MacBook Pro" }
    }

    private func installJunk() {
        SystemCleanerManager.shared.junkCategories = [("caches", "internaldrive", 2_400), ("logs", "doc.text", 310), ("developer", "hammer", 5_100)].map { id, icon, megabytes in
            let bytes = Int64(megabytes) * 1_000_000
            return JunkCategoryItem(id: id, icon: icon, sizeBytes: bytes, children: [
                JunkItem(id: "demo-\(id)", name: "Demo", url: URL(fileURLWithPath: "/tmp/demo-\(id)"), sizeBytes: bytes, isSelected: true, lockReason: nil)])
        }
    }

    /// Fills the charts with a scripted half minute that ends now. `alert` shows high memory pressure on a hot Mac.
    private func installMetrics(alert: Bool) {
        let system = ScriptedSystem(cpu: [12, 18, 14, 30, 22, 16, 40, 26, 18, 12, 15, 9],
                                    ram: alert ? [50, 52, 55, 58, 62, 66, 70, 74, 79, 82, 85, 86] : [44, 45, 45, 47, 46, 48, 48, 50, 49, 49, 50, 49],
                                    gpu: [8, 12, 10, 22, 30, 18, 14, 25, 20, 12, 18, 16], level: alert ? .warning : .normal)
        SystemSamplingServices.current = system
        ThermalSamplingServices.current = FixedThermal(celsius: alert ? 96 : 41)
        let monitor = SystemMonitorManager.shared, thermal = ThermalManager.shared
        monitor.setPopoverVisible(true)
        monitor.beginPreview()
        thermal.setPopoverVisible(true)
        let start = Date().addingTimeInterval(-32)
        for index in 0..<12 {
            let date = start.addingTimeInterval(Double(index) * 2.5)
            setFan(rpm: alert ? 1800 + Float(index) * 300 : [1200, 1300, 1500, 1900, 2300, 2100, 1800, 1700, 1600, 1500, 1400, 1400][index])
            monitor.refreshNow(at: date)
            thermal.refreshMetrics(at: date)
            system.advance()
        }
    }

    private func render(_ screen: Screen, dark: Bool, size: TextSize, height: CGFloat, suffix: String = "", to dir: URL) throws {
        let ui = UIState.shared
        ui.settingsOpen = screen.settings
        ui.selectedMainTab = screen.tab
        ui.hardwareSub = screen.hardware
        ui.toolsSub = screen.tools
        SystemCleanerManager.shared.selectedSection = screen.cleaner
        TextSizeStore.shared.size = size

        // A demo display, so images never show the names of the monitors attached to this Mac.
        DisplayManager.shared.monitors = [DisplayInfo(id: CGMainDisplayID(), name: "Built-in Retina Display", isBuiltIn: true,
                                                      brightness: 0.74, isConnected: true, resolution: "1800 × 1169")]
        AppearanceManager.shared.mode = dark ? 2 : 1
        defer { AppearanceManager.shared.mode = 0 }

        let host = NSHostingView(rootView: MainView(displayManager: DisplayManager.shared, height: height, season: season)
            .environment(\.colorScheme, dark ? .dark : .light))
        host.frame = NSRect(x: 0, y: 0, width: PopoverSize.width, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.appearance = window.appearance
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        if screen.tab == 2 && screen.tools == 2 {
            EnergyMonitorManager.shared.processes = [("Xcode", 84.0, 2100.0, 92.0), ("Safari", 22, 900, 31), ("WindowServer", 9, 340, 12)]
                .enumerated().map { ProcessEnergy(pid: 900_000 + $0.offset, name: $0.element.0, cpu: $0.element.1, memoryMB: $0.element.2, power: $0.element.3) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
        if screen.tab == 3 && screen.cleaner == 0 { installJunk(); RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        host.layoutSubtreeIfNeeded()

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        (window.appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
        }
        let sizeName = ["small", "default", "large"][size.rawValue + 1]
        let file = dir.appendingPathComponent("\(screen.name)-\(dark ? "dark" : "light")-\(sizeName)\(suffix).png")
        try rep.representation(using: .png, properties: [:])?.write(to: file)
        window.contentView = nil
    }

    /// The reporting card (Settings → Diagnostics) and the "Report a problem" window.
    @Test func renderReporting() throws {
        _ = NSApplication.shared
        let only = ProcessInfo.processInfo.environment["LEANMAC_SNAPSHOT_ONLY"]
        guard only == nil || "reporting".hasPrefix(only!) || only!.hasPrefix("reporting") else { return }
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LEANMAC_SNAPSHOT_DIR"]!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let env = ReportEnvironment(appVersion: "1.7.0", appBuild: 29, osVersion: "26.2.0", model: "Mac15,6", arch: "arm64",
                                    locale: "en_US", redactor: LogRedactor(homeDirectory: "/Users/demo", identifiers: []), logFiles: [])
        let services = ReportingServices(uploader: ReportingServices.inert.uploader, crashSources: [],
                                         queue: ReportQueue(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                                         environment: env, isEnabled: true)
        let reporter = ErrorReporter(defaults: UserDefaults(suiteName: "snapshot-\(UUID().uuidString)")!, services: services)
        for dark in [true, false] {
            try snapshot(AnyView(ReportingSettingsCard(reporter: reporter, openReport: {}).padding(16).background(Pal.bg)),
                         size: NSSize(width: PopoverSize.width, height: 160), dark: dark,
                         to: dir.appendingPathComponent("reporting-settings-\(dark ? "dark" : "light").png"))
            try snapshot(AnyView(ReportProblemView(reporter: reporter, close: {})),
                         size: NSSize(width: 520, height: 600), dark: dark,
                         to: dir.appendingPathComponent("reporting-window-\(dark ? "dark" : "light").png"))
        }
    }

    private func snapshot(_ view: AnyView, size: NSSize, dark: Bool, to file: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.backgroundColor = dark ? .windowBackgroundColor : .white
        window.contentView = host
        host.appearance = window.appearance
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        window.appearance!.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        try rep.representation(using: .png, properties: [:])?.write(to: file)
        window.contentView = nil
    }

    @Test func renderAllScreens() throws {
        _ = NSApplication.shared
        installFakeBattery()
        installMetrics(alert: false)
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
        if only == nil || only == "alert" {
            installMetrics(alert: true)
            for dark in [true, false] {
                try render(screens[0], dark: dark, size: .standard, height: 720, suffix: "-alert", to: dir)
                try render(screens[3], dark: dark, size: .standard, height: height, suffix: "-alert", to: dir)
            }
        }
        TextSizeStore.shared.size = .standard
    }
}
