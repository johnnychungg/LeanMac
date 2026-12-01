// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import IOKit
import LeanDomain

// MARK: - Native Apple Silicon IOHID Temperature Reader

private typealias FnCreateWithType = @convention(c) (CFAllocator?, UInt32, CFDictionary?) -> Unmanaged<CFTypeRef>?
private typealias FnCopyServices = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
private typealias FnCopyProperty = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
private typealias FnCopyEvent = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
private typealias FnGetFloat = @convention(c) (CFTypeRef, UInt32) -> Double

private class AppleSiliconHIDReader {
    private var client: CFTypeRef?
    private var cachedServices: [(service: CFTypeRef, name: String)] = []
    private var lastDiscoveryTime: TimeInterval = 0

    private var fnCreate: FnCreateWithType?
    private var fnCopyServices: FnCopyServices?
    private var fnCopyProperty: FnCopyProperty?
    private var fnCopyEvent: FnCopyEvent?
    private var fnGetFloat: FnGetFloat?

    init() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return }
        if let s = dlsym(handle, "IOHIDEventSystemClientCreateWithType") { fnCreate = unsafeBitCast(s, to: FnCreateWithType.self) }
        if let s = dlsym(handle, "IOHIDEventSystemClientCopyServices") { fnCopyServices = unsafeBitCast(s, to: FnCopyServices.self) }
        if let s = dlsym(handle, "IOHIDServiceClientCopyProperty") { fnCopyProperty = unsafeBitCast(s, to: FnCopyProperty.self) }
        if let s = dlsym(handle, "IOHIDServiceClientCopyEvent") { fnCopyEvent = unsafeBitCast(s, to: FnCopyEvent.self) }
        if let s = dlsym(handle, "IOHIDEventGetFloatValue") { fnGetFloat = unsafeBitCast(s, to: FnGetFloat.self) }
    }

    func readTemperatures() -> (cpuAvg: Double, cpuPeak: Double, gpuAvg: Double, battery: Double, nand: Double, hotspot: Double, sensors: [SensorReading]) {
        guard let create = fnCreate, let copyServ = fnCopyServices, let copyProp = fnCopyProperty,
              let copyEvt = fnCopyEvent, let getFloat = fnGetFloat else {
            return (0, 0, 0, 0, 0, 0, [])
        }

        let now = ProcessInfo.processInfo.systemUptime
        if client == nil {
            client = create(kCFAllocatorDefault, 1, nil)?.takeRetainedValue()
        }
        guard let c = client else { return (0, 0, 0, 0, 0, 0, []) }

        // Refresh services every 60s (using takeRetainedValue so CFArray & CFString never leak!)
        if cachedServices.isEmpty || (now - lastDiscoveryTime > 60) {
            cachedServices.removeAll(keepingCapacity: true)
            if let servCF = copyServ(c)?.takeRetainedValue() {
                let count = CFArrayGetCount(servCF)
                for i in 0..<count {
                    guard let rawPtr = CFArrayGetValueAtIndex(servCF, i) else { continue }
                    let s = Unmanaged<CFTypeRef>.fromOpaque(rawPtr).takeUnretainedValue()
                    // Keep only the sensors that are needed (CPU/GPU/battery/SSD/board for M1–M5) to reduce the cost of scanning HID.
                    if let nameRef = copyProp(s, "Product" as CFString)?.takeRetainedValue(),
                       let name = nameRef as? String, Self.isUsedSensor(name) {
                        cachedServices.append((service: s, name: name))
                    }
                }
            }
            lastDiscoveryTime = now
        }

        var cpuTemps: [Double] = []
        var gpuTemps: [Double] = []
        var batteryTemps: [Double] = []
        var nandTemps: [Double] = []
        var hotspotTemps: [Double] = []
        var sensorList: [SensorReading] = []

        let kIOHIDEventTypeTemperature: Int64 = 15
        let kIOHIDEventFieldTemperatureValue: UInt32 = (15 << 16) | 0

        for item in cachedServices {
            let s = item.service
            let name = item.name

            // takeRetainedValue() ensures ARC releases every IOHIDEvent at the end of each loop iteration!
            guard let evt = copyEvt(s, kIOHIDEventTypeTemperature, 0, 0)?.takeRetainedValue() else { continue }
            let temp = getFloat(evt, kIOHIDEventFieldTemperatureValue)
            guard temp > 15.0 && temp < 125.0 else { continue }

            if name.hasPrefix("PMU tdie") || name.hasPrefix("PMU2 tdie") {
                cpuTemps.append(temp)
                let coreIdx = name.replacingOccurrences(of: "PMU tdie", with: "").replacingOccurrences(of: "PMU2 tdie", with: " (P-Core ")
                let label = name.contains("PMU2") ? "CPU P-Core \(coreIdx.replacingOccurrences(of: " (P-Core ", with: ""))" : "CPU Core \(coreIdx)"
                sensorList.append(SensorReading(name: name, displayName: label, temp: temp, category: "CPU"))
            } else if name.hasPrefix("pACC MTR Temp Sensor") || name.hasPrefix("eACC MTR Temp Sensor") {
                cpuTemps.append(temp)
                let kind = name.hasPrefix("pACC") ? "P-Core" : "E-Core"
                let idx = name.split(separator: " ").last.map(String.init) ?? ""
                sensorList.append(SensorReading(name: name, displayName: "CPU \(kind) \(idx)", temp: temp, category: "CPU"))
            } else if name.hasPrefix("PMU tdev") || name.hasPrefix("PMU2 tdev") || name.hasPrefix("GPU MTR Temp Sensor") {
                gpuTemps.append(temp)
                let gpuIdx = name.hasPrefix("GPU")
                    ? (name.split(separator: " ").last.map(String.init) ?? "")
                    : name.replacingOccurrences(of: "PMU tdev", with: "").replacingOccurrences(of: "PMU2 tdev", with: " ")
                sensorList.append(SensorReading(name: name, displayName: tr("GPU Cluster \(gpuIdx)"), temp: temp, category: "GPU"))
            } else if name.contains("battery") {
                batteryTemps.append(temp)
                sensorList.append(SensorReading(name: name, displayName: tr("Battery Cell (Gas Gauge)"), temp: temp, category: tr("Battery")))
            } else if name.contains("NAND") {
                nandTemps.append(temp)
                sensorList.append(SensorReading(name: name, displayName: "SSD NVMe Flash", temp: temp, category: tr("Storage")))
            } else if name.contains("tcal") || name.hasPrefix("PMGR SOC Die Temp Sensor") {
                hotspotTemps.append(temp)
                sensorList.append(SensorReading(name: name, displayName: tr("Logic Board Hotspot"), temp: temp, category: tr("Logic Board")))
            }
        }

        let cpuAvg = cpuTemps.isEmpty ? 0.0 : (cpuTemps.reduce(0, +) / Double(cpuTemps.count))
        let cpuPeak = cpuTemps.max() ?? 0.0
        let gpuAvg = gpuTemps.isEmpty ? 0.0 : (gpuTemps.reduce(0, +) / Double(gpuTemps.count))
        let bat = batteryTemps.isEmpty ? 0.0 : (batteryTemps.reduce(0, +) / Double(batteryTemps.count))
        let nand = nandTemps.isEmpty ? 0.0 : (nandTemps.reduce(0, +) / Double(nandTemps.count))
        let hot = hotspotTemps.isEmpty ? 0.0 : (hotspotTemps.reduce(0, +) / Double(hotspotTemps.count))

        return (cpuAvg, cpuPeak, gpuAvg, bat, nand, hot, sensorList)
    }

    /// Pre-filters the HID sensors used below (covers both M1–M3 PMU and M4–M5 MTR/SOC).
    private static func isUsedSensor(_ name: String) -> Bool {
        name.hasPrefix("PMU tdie") || name.hasPrefix("PMU2 tdie") ||
            name.hasPrefix("pACC MTR Temp Sensor") || name.hasPrefix("eACC MTR Temp Sensor") ||
            name.hasPrefix("PMU tdev") || name.hasPrefix("PMU2 tdev") ||
            name.hasPrefix("GPU MTR Temp Sensor") ||
            name.contains("battery") || name.contains("NAND") ||
            name.contains("tcal") || name.hasPrefix("PMGR SOC Die Temp Sensor")
    }

    deinit {
        cachedServices.removeAll()
        client = nil
    }
}

// MARK: - AppleSMC Core Temperature Reader

private struct SMCSensorKey {
    enum Group { case cpu, gpu, memory, battery, nand, hotspot }
    let code: UInt32
    let name: String
    let label: String
    let group: Group
}

/// Reads real CPU/GPU core temperatures from AppleSMC (type `flt `), the same source as Macs Fan Control / Stats.
/// Only reads the core-sensor keys verified for each M1–M5 chip generation
/// (from the `exelban/stats` table); it does NOT scan every `Tp*` key: on M2, keys such as
/// `Tp02/Tp06/Tp0A/Tp0E/Tp0g/Tp0k/Tp0o/Tp0s` are not CPU cores and always read 15–20°C higher,
/// which would make the "hottest CPU" value jump artificially.
/// No root needed. The 80-byte struct layout follows `SMCKeyData_t` from smc.c.
private final class SMCTempReader {
    private var conn: io_connect_t = 0
    private var keys: [SMCSensorKey]?   // nil = not probed yet
    private var lastGood: [UInt32: Double] = [:]

    init() {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard svc != 0 else { return }
        if IOServiceOpen(svc, mach_task_self_, 0, &conn) != KERN_SUCCESS { conn = 0 }
        IOObjectRelease(svc)
    }

    deinit { if conn != 0 { IOServiceClose(conn) } }

    private static func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        b[o..<o + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }

    /// cmd: 5 = read value, 8 = get key by index, 9 = get key info.
    private func call(cmd: UInt8, key: UInt32 = 0, index: UInt32 = 0, size: UInt32 = 0) -> [UInt8]? {
        guard conn != 0 else { return nil }
        var inp = [UInt8](repeating: 0, count: 80)
        withUnsafeBytes(of: key) { inp.replaceSubrange(0..<4, with: $0) }
        withUnsafeBytes(of: size) { inp.replaceSubrange(28..<32, with: $0) }
        inp[42] = cmd
        withUnsafeBytes(of: index) { inp.replaceSubrange(44..<48, with: $0) }
        var out = [UInt8](repeating: 0, count: 80)
        var outSize = 80
        let kr = IOConnectCallStructMethod(conn, 2, inp, 80, &out, &outSize)
        return kr == KERN_SUCCESS && out[40] == 0 ? out : nil
    }

    /// Apple Silicon generation from `machdep.cpu.brand_string` ("Apple M2", "Apple M3 Max", ...). 0 = unknown.
    private static func chipGeneration() -> Int {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        let brand = String(cString: buf)
        guard let r = brand.range(of: "Apple M") else { return 0 }
        return Int(brand[r.upperBound...].prefix(while: { $0.isNumber })) ?? 0
    }

    /// Verified core-sensor key table per chip generation (source: exelban/stats `values.swift`).
    /// Keys that do not exist on a specific variant (Air/Pro/Max/Ultra) are skipped automatically while probing.
    private static func catalog(for gen: Int) -> (cpu: [(key: String, label: String)], gpu: [String]) {
        func cores(_ keys: [String], _ kind: String) -> [(key: String, label: String)] {
            keys.enumerated().map { (key: $0.element, label: "CPU \(kind) \($0.offset + 1)") }
        }
        switch gen {
        case 1:
            return (cores(["Tp09", "Tp0T"], "E-Core") +
                    cores(["Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"], "P-Core"),
                    ["Tg05", "Tg0D", "Tg0L", "Tg0T"])
        case 2:
            return (cores(["Tp1h", "Tp1t", "Tp1p", "Tp1l"], "E-Core") +
                    cores(["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j"], "P-Core"),
                    ["Tg0f", "Tg0j"])
        case 3:
            return (cores(["Te05", "Te0L", "Te0P", "Te0S"], "E-Core") +
                    cores(["Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E",
                           "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"], "P-Core"),
                    ["Tf14", "Tf18", "Tf19", "Tf1A", "Tf24", "Tf28", "Tf29", "Tf2A"])
        case 4:
            return (cores(["Te05", "Te0S", "Te09", "Te0H"], "E-Core") +
                    cores(["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"], "P-Core"),
                    ["Tg0G", "Tg0H", "Tg1U", "Tg1k", "Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0k"])
        case 5:
            return (cores(["Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K"], "Super-Core") +
                    cores(["Tp0O", "Tp0R", "Tp0U", "Tp0X", "Tp0a", "Tp0d",
                           "Tp0g", "Tp0j", "Tp0m", "Tp0p", "Tp0u", "Tp0y"], "P-Core"),
                    ["Tg0U", "Tg0X", "Tg0d", "Tg0g", "Tg0j", "Tg1Y", "Tg1c", "Tg1g"])
        default:
            // Chip generation not verified → do not guess, let HID act as the fallback.
            return ([], [])
        }
    }

    private func discover() -> [SMCSensorKey] {
        let flt = Self.fourCC("flt ")
        func probe(_ name: String, _ label: String, _ group: SMCSensorKey.Group) -> SMCSensorKey? {
            let code = Self.fourCC(name)
            guard let info = call(cmd: 9, key: code),
                  Self.u32(info, 28) == 4, Self.u32(info, 32) == flt else { return nil }
            return SMCSensorKey(code: code, name: name, label: label, group: group)
        }

        let generation = Self.chipGeneration()
        let cat = Self.catalog(for: generation)
        var found: [SMCSensorKey] = cat.cpu.compactMap { probe($0.key, $0.label, .cpu) }
        var gpuIndex = 0
        for key in cat.gpu {
            if let k = probe(key, "GPU \(gpuIndex + 1)", .gpu) {
                found.append(k)
                gpuIndex += 1
            }
        }
        // Verified memory-area sensors on M4 models that expose them (Stats sensor catalog).
        if generation == 4 {
            for key in ["Tm0p", "Tm1p", "Tm2p"] {
                if let sensor = probe(key, tr("Memory proximity"), .memory) { found.append(sensor) }
            }
        }
        // Verified LPDDR5 sensor on M2 models that expose it (MacMonitor's measurements).
        if generation == 2, let sensor = probe("Tm0B", tr("Memory temperature"), .memory) {
            found.append(sensor)
        }
        if let k = probe("TB0T", "Battery", .battery) { found.append(k) }
        if let k = probe("TH0x", "NAND", .nand) { found.append(k) }
        if let k = probe("TW0P", "Airport", .hotspot) { found.append(k) }
        if let k = probe("TPMP", "PMU", .hotspot) { found.append(k) }
        return found
    }

    /// Reads CPU, GPU and auxiliary sensor temperatures from the SMC (M1–M5 Air/Pro/Max/Ultra).
    func read() -> SMCTemperatures {
        if keys == nil { keys = discover() }
        var cpu: [SensorReading] = [], gpu: [SensorReading] = [], memory: [SensorReading] = []
        var bat: Double = 0, nand: Double = 0, hot: Double = 0

        for k in keys ?? [] {
            var sample: Double?
            if let v = call(cmd: 5, key: k.code, size: 4) {
                let raw = Double(Float(bitPattern: Self.u32(v, 48)))
                if raw >= 10.0 && raw < 120.0 { sample = raw }
            }
            // M2 sensors sometimes return 0 / garbage → keep the last valid value (like Stats).
            if let sample { lastGood[k.code] = sample }
            guard let t = sample ?? lastGood[k.code] else { continue }

            switch k.group {
            case .cpu:
                cpu.append(SensorReading(name: k.name, displayName: "\(k.label) (\(k.name))", temp: t, category: "CPU"))
            case .gpu:
                gpu.append(SensorReading(name: k.name, displayName: "\(k.label) (\(k.name))", temp: t, category: "GPU"))
            case .memory:
                memory.append(SensorReading(name: k.name, displayName: "\(k.label) (\(k.name))", temp: t, category: "RAM"))
            case .battery:
                bat = t
            case .nand:
                nand = t
            case .hotspot:
                hot = max(hot, t)
            }
        }
        return (cpu, gpu, memory, bat, nand, hot)
    }
}

// MARK: - Thermal Manager Engine (Temperature Monitoring Only)

/// Reads Apple Silicon HID/PMU temperature sensors and exposes them to the UI.
///
/// LeanMac does not control the fans.
@MainActor
package final class IOKitThermalSampler: ThermalSampling {
    private lazy var hidReader = AppleSiliconHIDReader()
    private lazy var smcReader = SMCTempReader()

    package init() {}
    package func smcTemperatures() -> SMCTemperatures { smcReader.read() }
    package func hidTemperatures() -> HIDTemperatures { hidReader.readTemperatures() }

    package func hardwareName() -> String? {
        // 1. Try reading exact Apple Silicon marketing name from IODeviceTree:/product ("product-name")
        let productEntry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        if productEntry != 0 {
            defer { IOObjectRelease(productEntry) }
            if let prop = IORegistryEntryCreateCFProperty(productEntry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data,
               let name = String(data: prop, encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0 \t\n")),
               !name.isEmpty {
                // Strip parenthetical year/size if desired or keep concise family + chip
                if let parenIdx = name.firstIndex(of: "(") {
                    let baseName = String(name[..<parenIdx]).trimmingCharacters(in: .whitespaces)
                    if !baseName.isEmpty {
                        return baseName
                    }
                }
                return name
            }
        }

        return nil
    }
}
