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

@MainActor
package protocol SystemSampling {
    func coreTicks() -> [SystemCoreTicks]?
    func memory() -> MemoryStats?
    func memoryPressure() -> MemoryPressure?
    func gpuUtilization() -> Double?
}

@MainActor
package enum SystemSamplingServices {
    package static var current: any SystemSampling = UnavailableSystemSampler()
}

private struct UnavailableSystemSampler: SystemSampling {
    func coreTicks() -> [SystemCoreTicks]? { nil }
    func memory() -> MemoryStats? { nil }
    func memoryPressure() -> MemoryPressure? { nil }
    func gpuUtilization() -> Double? { nil }
}
