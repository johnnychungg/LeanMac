// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import AppKit
import LeanDomain

@MainActor
public class ThermalManager: ObservableObject {
    public static let shared = ThermalManager()

    @Published public var machineModelName: String = "Mac"

    // Real-Time Temperatures (°C)
    @Published public var cpuAvgTemp: Double = 0.0
    @Published public var cpuPeakTemp: Double = 0.0
    @Published public var gpuAvgTemp: Double = 0.0
    @Published public var batteryTemp: Double = 0.0
    @Published public var ssdTemp: Double = 0.0
    @Published public var hotspotTemp: Double = 0.0

    // Detailed Sensor Breakdown
    @Published public var detailedSensors: [SensorReading] = []
    var memoryTemperature: Double? {
        let readings = detailedSensors.filter { $0.category == "RAM" }
        guard !readings.isEmpty else { return nil }
        return readings.reduce(0) { $0 + $1.temp } / Double(readings.count)
    }
    @Published public var isDetailExpanded: Bool = false

    // UI View State (Stored here to prevent CommandLineTools SwiftUIMacros @State crash)
    @Published public var selectedSection: Int = 0 // 0: Battery & SMC power, 1: Temperatures & sensors
    @Published public var isRefreshing: Bool = false

    // Thermal Throttling & Status
    @Published public var thermalStateDescription: String = "Cool (Normal)"
    @Published public var isThrottling: Bool = false

    // Menu Bar live temperature pill
    @Published public var showMenuBarMetrics: Bool = UserDefaults.standard.bool(forKey: "show_menubar_thermal") {
        didSet {
            UserDefaults.standard.set(showMenuBarMetrics, forKey: "show_menubar_thermal")
            updateMenuBarDisplay()
            syncPollingState()
        }
    }
    public var onMenuBarUpdate: ((String?) -> Void)?

    private var pollTimer: Timer?
    private var pollInterval: TimeInterval = 0
    private var isPopoverVisible: Bool = false

    /// State thresholds use the AVERAGE CPU temperature (not a single momentary peak core).
    /// Apple Silicon: light use ~40–65°C, medium load 65–85°C, heavy load > 85°C (throttling ~100°C+).
    public nonisolated static let warmThreshold: Double = 65.0
    public nonisolated static let hotThreshold: Double = 85.0

    /// EMA smoothing factor (2.5 s samples), filtering momentary spikes when one core wakes for a few milliseconds.
    private static let emaAlpha: Double = 0.4

    /// Representative temperature shown on the badge / menu bar: average CPU.
    public var displayTemp: Double { cpuAvgTemp > 0 ? cpuAvgTemp : cpuPeakTemp }

    public enum ThermalLevel { case cool, warm, hot }
    public var thermalLevel: ThermalLevel {
        let t = displayTemp
        if t < Self.warmThreshold { return .cool }
        if t < Self.hotThreshold { return .warm }
        return .hot
    }

    private func smooth(_ previous: Double, _ sample: Double) -> Double {
        guard previous > 0 else { return sample }
        return previous + Self.emaAlpha * (sample - previous)
    }

    private init() {
        loadMachineHardwareInfo()
        refreshMetrics()
        startPolling()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(thermalStateChanged),
            name: ProcessInfo.thermalStateDidChangeNotification,
            object: nil
        )
    }

    private func loadMachineHardwareInfo() {
        if let name = ThermalSamplingServices.current.hardwareName() {
            machineModelName = name
            return
        }

        // 2. Fallback to sysctl hw.model mapping (M1–M5 Air, Pro, Max, Ultra)
        var size: size_t = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let modelString = String(cString: model)
        let modelLower = modelString.lowercased()

        if modelLower.contains("air") ||
            modelString.hasPrefix("Mac14,2") || modelString.hasPrefix("Mac14,15") ||
            modelString.hasPrefix("Mac15,12") || modelString.hasPrefix("Mac15,13") ||
            modelString.hasPrefix("Mac16,12") || modelString.hasPrefix("Mac16,13") {
            self.machineModelName = "MacBook Air"
        } else if modelString.hasPrefix("MacBook8,") ||
                    modelString.hasPrefix("MacBook9,") ||
                    modelString.hasPrefix("MacBook10,") {
            self.machineModelName = "MacBook (12-inch)"
        } else if modelLower.contains("mini") || modelString == "Mac14,3" || modelString == "Mac14,12" ||
                    modelString.hasPrefix("Mac16,10") || modelString.hasPrefix("Mac16,11") || modelString.hasPrefix("Mac16,15") {
            self.machineModelName = "Mac mini"
        } else if modelLower.contains("studio") || modelString.hasPrefix("Mac13,") ||
                    modelString == "Mac14,13" || modelString == "Mac14,14" ||
                    modelString == "Mac15,14" || modelString == "Mac16,9" {
            self.machineModelName = "Mac Studio"
        } else if modelString == "Mac14,8" {
            self.machineModelName = "Mac Pro"
        } else if modelLower.contains("imac") || modelString == "Mac15,4" || modelString == "Mac15,5" ||
                    modelString == "Mac16,2" || modelString == "Mac16,3" {
            self.machineModelName = "iMac"
        } else if modelLower.contains("pro") ||
                    modelString.hasPrefix("MacBookPro") ||
                    modelString.hasPrefix("Mac14,") ||
                    modelString.hasPrefix("Mac15,") ||
                    modelString.hasPrefix("Mac16,") ||
                    modelString.hasPrefix("Mac17,") {
            self.machineModelName = "MacBook Pro"
        } else {
            self.machineModelName = modelString.isEmpty ? "Mac" : modelString
        }
    }

    // MARK: - Polling & Refresh Metrics

    public func setPopoverVisible(_ visible: Bool) {
        isPopoverVisible = visible
        if visible {
            refreshMetrics()
        }
        syncPollingState()
    }

    private func startPolling() {
        syncPollingState()
    }

    private var wantsMenuBarTemperature: Bool {
        let preset = SystemMonitorManager.shared.menuBarPreset
        return preset == .compact || (preset == .custom && showMenuBarMetrics)
    }

    func refreshMenuBarPreset() {
        syncPollingState()
        updateMenuBarDisplay()
    }

    private func syncPollingState() {
        let desiredInterval: TimeInterval
        if isPopoverVisible {
            desiredInterval = 2.5
        } else if wantsMenuBarTemperature {
            // When the popover is closed but the menu bar temperature is on:
            // drop to 5 s with a tolerance to save wakeups.
            desiredInterval = 5.0
        } else {
            // Popover closed and no menu bar temperature -> zero wakeups!
            desiredInterval = 0
        }

        if desiredInterval <= 0 {
            pollTimer?.invalidate()
            pollTimer = nil
            pollInterval = 0
            return
        }

        guard pollTimer == nil || pollInterval != desiredInterval else { return }
        pollTimer?.invalidate()
        pollInterval = desiredInterval
        let t = Timer(timeInterval: desiredInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshMetrics()
            }
        }
        t.tolerance = desiredInterval >= 5.0 ? 1.0 : 0.4
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    /// Fan speeds, or nil when unavailable. Read only while the popover is open.
    @Published public private(set) var fans: FanReading?
    /// Recent speeds, for a steady display on Macs that do not report a target speed.
    @Published public private(set) var fanHistory = FanSpeedHistory()
    /// Recent speed of the fastest fan, as a percentage of its maximum, for the chart.
    @Published private(set) var fanLoadHistory = MetricHistory()
    /// Recent representative temperatures, for the chart.
    @Published private(set) var temperatureHistory = MetricHistory()
    /// Distinguishes waiting for the first reading from a failed reading.
    @Published public private(set) var fansRead = false

    public func refreshMetrics(at date: Date = Date()) {
        // While the popover is CLOSED, prefer reading only the SMC (a few very cheap keys) and skip the 45 HID sensors
        // when the SMC already has CPU data (fall back to HID completely if the SMC returns nothing).
        let smc = ThermalSamplingServices.current.smcTemperatures()
        if isPopoverVisible {
            let newFans = FanReader.read(from: BatteryServices.current.smc)
            if let newFans {
                var history = fanHistory
                history.record(newFans)
                if history != fanHistory { fanHistory = history }
                let loads = newFans.fans.compactMap { fan in
                    fan.maxRPM > 0 ? fan.rpm.map { Double($0) / Double(fan.maxRPM) * 100 } : nil
                }
                if let load = loads.max() { fanLoadHistory.record(load, at: date) }
            }
            if newFans != fans { fans = newFans }
            if !fansRead { fansRead = true }
        }
        var cpu = 0.0, peak = 0.0, gpu = 0.0, bat = 0.0, nand = 0.0, hot = 0.0
        var sensors: [SensorReading] = []

        if isPopoverVisible || smc.cpu.isEmpty {
            (cpu, peak, gpu, bat, nand, hot, sensors) = ThermalSamplingServices.current.hidTemperatures()
        }

        // CPU/GPU: prefer the SMC (real core temperature on M1–M5 Air/Pro/Max/Ultra); HID PMU is the fallback.
        if !smc.cpu.isEmpty {
            let t = smc.cpu.map(\.temp)
            cpu = t.reduce(0, +) / Double(t.count)
            peak = t.max() ?? 0
            sensors.removeAll { $0.category == "CPU" }
        }
        if !smc.gpu.isEmpty {
            gpu = smc.gpu.map(\.temp).reduce(0, +) / Double(smc.gpu.count)
            sensors.removeAll { $0.category == "GPU" }
        }
        if bat <= 0 && smc.battery > 0 { bat = smc.battery }
        if nand <= 0 && smc.nand > 0 { nand = smc.nand }
        if hot <= 0 && smc.hotspot > 0 { hot = smc.hotspot }

        sensors = smc.cpu + smc.gpu + smc.memory + sensors
        let newCpu = cpu > 0 ? smooth(self.cpuAvgTemp, cpu) : 0
        let newPeak = peak > 0 ? smooth(self.cpuPeakTemp, peak) : 0
        let newGpu = gpu > 0 ? smooth(self.gpuAvgTemp, gpu) : 0

        if isPopoverVisible {
            if cpuAvgTemp != newCpu { cpuAvgTemp = newCpu }
            if cpuPeakTemp != newPeak { cpuPeakTemp = newPeak }
            if gpuAvgTemp != newGpu { gpuAvgTemp = newGpu }
            if displayTemp > 0 { temperatureHistory.record(displayTemp, at: date) }
            if abs(self.batteryTemp - bat) >= 0.05 { self.batteryTemp = bat }
            if bat > 0 && !BatteryManager.shared.hasIOKitTemperature && abs(BatteryManager.shared.temperature - bat) >= 0.05 {
                BatteryManager.shared.temperature = bat
            }
            if abs(self.ssdTemp - nand) >= 0.05 { self.ssdTemp = nand }
            if abs(self.hotspotTemp - hot) >= 0.05 { self.hotspotTemp = hot }
            if detailedSensors != sensors { detailedSensors = sensors }
        } else {
            // While the popover is CLOSED, only update @Published values when the rounded number changes (avoids SwiftUI churn)
            if Int(newCpu.rounded()) != Int(self.cpuAvgTemp.rounded()) { self.cpuAvgTemp = newCpu }
            if Int(newPeak.rounded()) != Int(self.cpuPeakTemp.rounded()) { self.cpuPeakTemp = newPeak }
            if Int(newGpu.rounded()) != Int(self.gpuAvgTemp.rounded()) { self.gpuAvgTemp = newGpu }
            if hot > 0 && Int(hot.rounded()) != Int(self.hotspotTemp.rounded()) { self.hotspotTemp = hot }
        }

        // 2. Read System Thermal Pressure
        let state = ProcessInfo.processInfo.thermalState
        let nextDesc: String
        let nextThrottle: Bool
        switch state {
        case .nominal, .fair:
            switch thermalLevel {
            case .cool: nextDesc = tr("Cool (Normal)")
            case .warm: nextDesc = tr("Warm (Moderate)")
            case .hot:  nextDesc = tr("Hot (Not throttling)")
            }
            nextThrottle = false
        case .serious:
            nextDesc = tr("Hot (Slight Throttling)")
            nextThrottle = true
        case .critical:
            nextDesc = tr("Critical (Heavy Throttling!)")
            nextThrottle = true
        @unknown default:
            nextDesc = tr("Normal")
            nextThrottle = false
        }
        if self.thermalStateDescription != nextDesc { self.thermalStateDescription = nextDesc }
        if self.isThrottling != nextThrottle { self.isThrottling = nextThrottle }

        // 3. Update Menu Bar Live Telemetry
        updateMenuBarDisplay()
    }

    @objc private func thermalStateChanged() {
        refreshMetrics()
    }

    /// Temperature string shown in the menu bar (`nil` when off or no data yet).
    public var menuBarDisplayText: String? {
        guard wantsMenuBarTemperature else { return nil }
        let temp = Int(displayTemp.rounded())
        guard temp > 0 else { return nil }
        return "\(temp)°C"
    }

    public func updateMenuBarDisplay() {
        onMenuBarUpdate?(menuBarDisplayText)
    }
}
