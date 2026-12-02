// SPDX-License-Identifier: GPL-3.0-only
import Foundation

package struct SystemCoreTicks {
    package let user: UInt32
    package let sys: UInt32
    package let idle: UInt32
    package let nice: UInt32

    package init(user: UInt32, sys: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.sys = sys
        self.idle = idle
        self.nice = nice
    }
}

package struct MemoryPressureSample {
    package let level: MemoryPressure?
    package let estimatedPercent: Int?

    package init(level: MemoryPressure?, availablePercent: Int?) {
        self.level = level
        // The kernel reports available memory as a percentage. Its complement
        // gives a numeric estimate, while the kernel's pressure state sets severity.
        self.estimatedPercent = availablePercent.flatMap { (0...100).contains($0) ? 100 - $0 : nil }
    }
}

@MainActor
package protocol SystemSampling {
    func coreTicks() -> [SystemCoreTicks]?
    func memory() -> MemoryStats?
    func memoryPressure() -> MemoryPressureSample?
    func gpuUtilization() -> Double?
}

@MainActor
package enum SystemSamplingServices {
    package static var current: any SystemSampling = UnavailableSystemSampler()
}

private struct UnavailableSystemSampler: SystemSampling {
    func coreTicks() -> [SystemCoreTicks]? { nil }
    func memory() -> MemoryStats? { nil }
    func memoryPressure() -> MemoryPressureSample? { nil }
    func gpuUtilization() -> Double? { nil }
}
