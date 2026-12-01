// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Darwin
import IOKit
import LeanDomain

@MainActor
package struct MachSystemSampler: SystemSampling {
    package init() {}

    /// Caches the host port and the kernel page size once:
    /// Every `mach_host_self()` call adds a Mach send right, so not caching it would leak ports.
    private static let machHostPort: mach_port_t = mach_host_self()
    private static let hostPageSizeBytes: UInt64 = {
        var size: vm_size_t = 0
        if host_page_size(machHostPort, &size) == KERN_SUCCESS, size > 0 {
            return UInt64(size)
        }
        return UInt64(vm_kernel_page_size)
    }()

    package func coreTicks() -> [SystemCoreTicks]? {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            Self.machHostPort,
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCpuInfo
        )
        guard result == KERN_SUCCESS, let info = cpuInfo else { return nil }

        defer {
            let byteSize = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), byteSize)
        }

        guard numCPUs > 0 else { return nil }

        var resultCores: [SystemCoreTicks] = []
        resultCores.reserveCapacity(Int(numCPUs))
        info.withMemoryRebound(to: processor_cpu_load_info_data_t.self, capacity: Int(numCPUs)) { loads in
            for i in 0..<Int(numCPUs) {
                let t = loads[i].cpu_ticks
                resultCores.append(SystemCoreTicks(
                    user: UInt32(t.0),
                    sys: UInt32(t.1),
                    idle: UInt32(t.2),
                    nice: UInt32(t.3)
                ))
            }
        }
        return resultCores
    }

    /// Reads RAM with the Activity Monitor formula (the maths lives in LeanDomain's MemoryStats).
    package func memory() -> MemoryStats? {
        let totalBytes = ProcessInfo.processInfo.physicalMemory
        guard totalBytes > 0, Self.hostPageSizeBytes > 0 else { return nil }

        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(Self.machHostPort, HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return MemoryStats(internalPages: UInt64(stats.internal_page_count), purgeablePages: UInt64(stats.purgeable_count),
                           wiredPages: UInt64(stats.wire_count), compressedPages: UInt64(stats.compressor_page_count),
                           pageSize: Self.hostPageSizeBytes, totalBytes: totalBytes)
    }

    package func memoryPressure() -> MemoryPressure? {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
        return MemoryPressure(sysctlLevel: Int(level))
    }

    package func gpuUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        let gpuKeys = ["Device Utilization %", "GPU Activity(%)", "Renderer Utilization %", "GPU Activity"]
        var bestUtil: Double?

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any] else {
                continue
            }

            if let agc = dict["AGCInfo"] as? [String: Any],
               (agc["poweredOffByAGC"] as? NSNumber)?.intValue == 1 {
                continue
            }

            guard let perf = dict["PerformanceStatistics"] as? [String: Any] else {
                continue
            }

            for key in gpuKeys {
                if let value = (perf[key] as? NSNumber)?.doubleValue {
                    let clamped = min(max(value, 0.0), 100.0)
                    bestUtil = max(bestUtil ?? 0.0, clamped)
                    break
                }
            }
        }
        return bestUtil
    }
}
