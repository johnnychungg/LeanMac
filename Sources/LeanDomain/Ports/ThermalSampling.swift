// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct SensorReading: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let displayName: String
    public let temp: Double
    public let category: String

    package init(name: String, displayName: String, temp: Double, category: String) {
        self.name = name
        self.displayName = displayName
        self.temp = temp
        self.category = category
    }
}

package typealias SMCTemperatures = (cpu: [SensorReading], gpu: [SensorReading], memory: [SensorReading],
                                     battery: Double, nand: Double, hotspot: Double)
package typealias HIDTemperatures = (cpuAvg: Double, cpuPeak: Double, gpuAvg: Double, battery: Double, nand: Double, hotspot: Double, sensors: [SensorReading])

@MainActor
package protocol ThermalSampling {
    func smcTemperatures() -> SMCTemperatures
    func hidTemperatures() -> HIDTemperatures
    func hardwareName() -> String?
}

@MainActor
package enum ThermalSamplingServices {
    package static var current: any ThermalSampling = UnavailableThermalSampler()
}

private struct UnavailableThermalSampler: ThermalSampling {
    func smcTemperatures() -> SMCTemperatures { ([], [], [], 0, 0, 0) }
    func hidTemperatures() -> HIDTemperatures { (0, 0, 0, 0, 0, 0, []) }
    func hardwareName() -> String? { nil }
}
