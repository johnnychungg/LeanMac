// SPDX-License-Identifier: GPL-3.0-only
import Testing
import Foundation
import LeanDomain
@testable import LeanPlatform

@Suite("Battery capacity reading")
struct BatteryCapacityReadingTests {
    @Test func readsCapacityFromBatteryDataOnNewerMacOS() {
        // macOS 26 on Apple Silicon: the mAh values exist only inside BatteryData.
        let dict: [String: Any] = ["MaxCapacity": 100, "BatteryData": [
            "DesignCapacity": 6249, "NominalChargeCapacity": 6031, "AppleRawMaxCapacity": 5879, "FullChargeCapacity": 5879]]
        let values = IOKitBatteryReader.capacityValues(dict)
        #expect(values.design == 6249)
        #expect(values.nominal == 6031)
        #expect(values.fullCharge == 5879)
    }

    @Test func prefersTopLevelValuesAndIgnoresZeros() {
        let dict: [String: Any] = ["DesignCapacity": 5000, "NominalChargeCapacity": 4500, "AppleRawMaxCapacity": 0,
                                   "BatteryData": ["DesignCapacity": 1, "FullChargeCapacity": 4400]]
        let values = IOKitBatteryReader.capacityValues(dict)
        #expect(values.design == 5000)
        #expect(values.nominal == 4500)
        #expect(values.fullCharge == 4400)
    }

    @Test func readsMaximumCapacityFromSystemProfiler() {
        let json = #"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":"95%"}}]}"#
        let shell = StubShell(output: json, exitCode: 0)
        #expect(SystemProfilerBatteryHealthReader(shell: shell).maximumCapacityPercent() == 95)
        #expect(shell.lastCall == "/usr/sbin/system_profiler SPPowerDataType -json")
        #expect(SystemProfilerBatteryHealthReader(shell: StubShell(output: json, exitCode: 1)).maximumCapacityPercent() == nil)
    }
}

private final class StubShell: ShellRunning, @unchecked Sendable {
    let output: String
    let exitCode: Int32
    private(set) var lastCall = ""
    init(output: String, exitCode: Int32) { self.output = output; self.exitCode = exitCode }
    func run(_ command: String) -> (output: String, exitCode: Int32) { lastCall = command; return (output, exitCode) }
    func execute(_ executable: String, arguments: [String], timeout: TimeInterval) -> (output: String, exitCode: Int32) {
        lastCall = ([executable] + arguments).joined(separator: " ")
        return (output, exitCode)
    }
}
