// SPDX-License-Identifier: GPL-3.0-only
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, version 3 of the License.
// See the LICENSE file in the repository root for the full text.

import Foundation
import LeanDomain
import AppKit
import Darwin

/// Tracks CPU, GPU and macOS memory pressure in process.
/// The polling timer only runs while at least one menu bar option is on, to keep idle CPU at 0%.
@MainActor
public final class SystemMonitorManager: ObservableObject {
    public static let shared = SystemMonitorManager()

    enum MenuBarPreset: Int { case icon, compact, custom }

    @Published var menuBarPreset = MenuBarPreset(rawValue: UserDefaults.standard.object(forKey: "menu_bar_preset") as? Int ?? 2) ?? .custom {
        didSet {
            UserDefaults.standard.set(menuBarPreset.rawValue, forKey: "menu_bar_preset")
            syncPollingState()
            ThermalManager.shared.refreshMenuBarPreset()
        }
    }

    private var wantsCPU: Bool { menuBarPreset == .compact || (menuBarPreset == .custom && showCPUMenuBar) }
    private var wantsRAM: Bool { menuBarPreset == .custom && showRAMMenuBar }
    private var wantsGPU: Bool { menuBarPreset == .custom && showGPUMenuBar }
    private var wantsNetwork: Bool { menuBarPreset == .custom && showNetMenuBar }

    private enum Keys {
        package static let legacyCPURAM = "show_menubar_cpu_ram"
        package static let showCPU = "show_menubar_cpu"
        package static let showRAM = "show_menubar_ram"
        package static let showGPU = "show_menubar_gpu"
    }

    @Published public var showCPUMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(showCPUMenuBar, forKey: Keys.showCPU)
            syncPollingState()
        }
    }

    @Published public var showRAMMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(showRAMMenuBar, forKey: Keys.showRAM)
            syncPollingState()
        }
    }

    @Published public var showGPUMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(showGPUMenuBar, forKey: Keys.showGPU)
            syncPollingState()
        }
    }

    @Published public private(set) var cpuUsagePercent: Double = 0.0
    @Published public private(set) var netDownBps: Double = 0
    @Published public private(set) var netUpBps: Double = 0
    @Published public var showNetMenuBar: Bool = UserDefaults.standard.bool(forKey: "show_menubar_net") {
        didSet { UserDefaults.standard.set(showNetMenuBar, forKey: "show_menubar_net"); syncPollingState() }
    }
    private var prevNet: [String: (rx: UInt32, tx: UInt32)] = [:]
    private var prevNetDate: Date?
    @Published private var memoryPressureSample: MemoryPressureSample?
    @Published private(set) var memoryStats: MemoryStats?
    public var memoryPressure: MemoryPressure? { memoryPressureSample?.level }
    var memoryPressurePercentLabel: String? { memoryPressureSample?.estimatedPercent.map { "\($0) %" } }
    @Published public private(set) var cpuSampleAvailable = false
    @Published public private(set) var gpuSampleAvailable = false
    @Published public private(set) var gpuUsagePercent: Double = 0.0
    @Published public private(set) var hasGPU: Bool = false

    /// Recent values for the charts.
    struct Histories: Equatable {
        var cpu = MetricHistory()
        var memory = MetricHistory()
        var gpu = MetricHistory()
        var netDown = MetricHistory()
        var netUp = MetricHistory()
    }
    @Published private(set) var histories = Histories()

    public var onStatsUpdate: (() -> Void)?

    private var prevSystemCoreTicks: [SystemCoreTicks]?
    private var pollTimer: Timer?
    /// Display/system is asleep (lid closed, sleep): do not sample, so the CPU is not woken for nothing.
    private var displaysAsleep = false
    private var sleepObservers: [NSObjectProtocol] = []
    private var initialDeltaTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var popoverVisible = false
    private var previewCount = 0

    /// True while a screen of the app needs live numbers (independent of what is pinned to the menu bar).
    private var isPreviewing: Bool { popoverVisible && previewCount > 0 }
    private var shouldSampleCPU: Bool { !displaysAsleep && (wantsCPU || popoverVisible) }

    public func setPopoverVisible(_ visible: Bool) {
        popoverVisible = visible
        syncPollingState()
    }

    /// The Thermals screen calls this when it appears/disappears so real CPU/RAM/GPU values are always shown.
    public func beginPreview() { previewCount += 1; syncPollingState() }
    public func endPreview() { previewCount = max(0, previewCount - 1); syncPollingState() }

    private init() {
        // The old version used one switch for CPU+RAM: when the new key is missing, inherit the old value for both.
        let defaults = UserDefaults.standard
        let legacy = defaults.bool(forKey: Keys.legacyCPURAM)
        self.showCPUMenuBar = defaults.object(forKey: Keys.showCPU) != nil ? defaults.bool(forKey: Keys.showCPU) : legacy
        self.showRAMMenuBar = defaults.object(forKey: Keys.showRAM) != nil ? defaults.bool(forKey: Keys.showRAM) : legacy
        self.showGPUMenuBar = UserDefaults.standard.bool(forKey: Keys.showGPU)

        if let initialGPU = SystemSamplingServices.current.gpuUtilization() {
            self.hasGPU = true
            self.gpuUsagePercent = initialGPU
            self.gpuSampleAvailable = true
        } else {
            self.hasGPU = false
        }

        // Reset the CPU baseline right after wake from sleep to avoid a garbage delta
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWake()
            }
        }

        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            sleepObservers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.displaysAsleep = true; self?.syncPollingState() }
            })
        }
        sleepObservers.append(nc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.displaysAsleep else { return }
                self.displaysAsleep = false
                self.prevSystemCoreTicks = nil
                self.syncPollingState()
            }
        })

        syncPollingState()
    }

    deinit {
        pollTimer?.invalidate()
        initialDeltaTask?.cancel()
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    /// Summary string shown in the menu bar for the options that are on.
    public func formattedMenuBarSummary() -> String? {
        var parts: [String] = []
        if wantsCPU && cpuSampleAvailable {
            parts.append("CPU \(Int(cpuUsagePercent.rounded())) %")
        }
        if wantsRAM, let reading = memoryPressurePercentLabel ?? memoryPressure?.displayLabel {
            parts.append("RAM \(reading)")
        }
        if wantsGPU && gpuSampleAvailable {
            let gpu = Int(gpuUsagePercent.rounded())
            parts.append("GPU \(gpu) %")
        }
        if wantsNetwork {
            parts.append("↓\(NetRate.format(netDownBps, compact: true)) ↑\(NetRate.format(netUpBps, compact: true))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Takes one immediate sample for the preview UI or right after a toggle is switched on.
    public func refreshNow(at date: Date = Date()) {
        sampleMetrics(at: date)
    }

    private func handleSystemWake() {
        prevSystemCoreTicks = nil
        cpuSampleAvailable = false
        syncPollingState()
    }

    private func syncPollingState() {
        if !shouldSampleCPU {
            initialDeltaTask?.cancel()
            initialDeltaTask = nil
            prevSystemCoreTicks = nil
        }

        let shouldPoll = !displaysAsleep && (shouldSampleCPU || wantsRAM || wantsGPU || wantsNetwork || isPreviewing)
        guard shouldPoll else {
            pollTimer?.invalidate()
            pollTimer = nil
            onStatsUpdate?()
            return
        }

        let needsInitialCPUDelta = shouldSampleCPU && (prevSystemCoreTicks == nil || !cpuSampleAvailable)
        sampleMetrics()

        if needsInitialCPUDelta && initialDeltaTask == nil {
            initialDeltaTask = Task { [weak self] in
                do {
                    try await Task.sleep(nanoseconds: 150_000_000)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                self.initialDeltaTask = nil
                if self.shouldSampleCPU { self.sampleMetrics() }
            }
        }

        if pollTimer == nil {
            let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.sampleMetrics()
                }
            }
            timer.tolerance = 0.4
            RunLoop.main.add(timer, forMode: .common)
            pollTimer = timer
        }
    }

    private func sampleMetrics(at date: Date = Date()) {
        var recent = histories
        if shouldSampleCPU, let cores = SystemSamplingServices.current.coreTicks() {
            if let prev = prevSystemCoreTicks, let usage = Self.computeCPUDelta(from: prev, to: cores) {
                cpuUsagePercent = usage
                recent.cpu.record(usage, at: date)
                if !cpuSampleAvailable { cpuSampleAvailable = true }
            }
            prevSystemCoreTicks = cores
        }
        if wantsRAM || isPreviewing {
            memoryPressureSample = SystemSamplingServices.current.memoryPressure()
            if let percent = memoryPressureSample?.estimatedPercent { recent.memory.record(Double(percent), at: date) }
        }
        if isPreviewing {
            memoryStats = SystemSamplingServices.current.memory()
        }

        if wantsNetwork || isPreviewing {
            if sampleNetwork() {
                recent.netDown.record(netDownBps, at: date)
                recent.netUp.record(netUpBps, at: date)
            }
        } else {
            prevNet.removeAll(); prevNetDate = nil
        }

        if wantsGPU || isPreviewing {
            let measured = SystemSamplingServices.current.gpuUtilization()
            gpuSampleAvailable = measured != nil
            if let gpu = measured {
                self.hasGPU = true
                self.gpuUsagePercent = gpu
                recent.gpu.record(gpu, at: date)
            }
        }
        if recent != histories { histories = recent }

        onStatsUpdate?()
    }

    // MARK: - Low-Level Mach & IOKit Samplers

    /// Wrapping subtraction (`&-`) per core on `UInt32` avoids a 100% CPU spike when a counter wraps past 2^32 ticks after a long uptime.
    static func computeCPUDelta(from prev: [SystemCoreTicks], to curr: [SystemCoreTicks]) -> Double? {
        guard prev.count == curr.count else { return nil }
        var totalActive: UInt64 = 0
        var totalTicks: UInt64 = 0

        for i in 0..<curr.count {
            let userDiff = UInt64(curr[i].user &- prev[i].user)
            let sysDiff = UInt64(curr[i].sys &- prev[i].sys)
            let idleDiff = UInt64(curr[i].idle &- prev[i].idle)
            let niceDiff = UInt64(curr[i].nice &- prev[i].nice)

            let active = userDiff &+ sysDiff &+ niceDiff
            totalActive &+= active
            totalTicks &+= active &+ idleDiff
        }

        guard totalTicks > 0 else { return nil }
        return min(max(Double(totalActive) / Double(totalTicks) * 100.0, 0.0), 100.0)
    }

    /// Returns true when it measured new speeds (the first call only sets the baseline).
    private func sampleNetwork() -> Bool {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return false }
        defer { freeifaddrs(ifap) }
        var current: [String: (rx: UInt32, tx: UInt32)] = [:]
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = ptr {
            defer { ptr = ifa.pointee.ifa_next }
            guard let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  let data = ifa.pointee.ifa_data else { continue }
            let name = String(cString: ifa.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }
            let d = data.assumingMemoryBound(to: if_data.self).pointee
            current[name] = (d.ifi_ibytes, d.ifi_obytes)
        }
        let now = Date()
        var measured = false
        if let prevDate = prevNetDate {
            let dt = now.timeIntervalSince(prevDate)
            if dt > 0.2 {
                var rx: UInt64 = 0, tx: UInt64 = 0
                for (name, cur) in current {
                    if let p = prevNet[name] {
                        rx &+= NetRate.delta(prev: p.rx, cur: cur.rx)
                        tx &+= NetRate.delta(prev: p.tx, cur: cur.tx)
                    }
                }
                netDownBps = Double(rx) / dt
                netUpBps = Double(tx) / dt
                measured = true
            }
        }
        prevNet = current
        prevNetDate = now
        return measured
    }


}

extension MemoryPressure {
    static var percentageHelp: String {
        tr("The Memory Pressure percentage is estimated as 100% minus system-wide available memory. The color follows the macOS pressure status.")
    }

    var displayLabel: String {
        switch self {
        case .normal: return tr("Normal")
        case .warning: return tr("Warning")
        case .critical: return tr("Critical")
        }
    }
}
