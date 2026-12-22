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

    @Test func readsTheDailyLogDirectory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let reader = SystemProfilerBatteryHealthReader(shell: StubShell(output: "", exitCode: 1), logDirectory: dir)
        #expect(reader.dailyAverageCapacity() == nil)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func write(_ name: String, daysAgo: Double, capacity: Int) throws {
            let stamp = formatter.string(from: Date().addingTimeInterval(-daysAgo * 86400))
            try "TimeStamp,NominalChargeCapacity\n\(stamp),\(capacity)\n".write(
                to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        // Ordered by date, not by the version in the name; other logs are ignored.
        try write("BDC_Daily_version9.9_2025-01-01_00:00:00.csv", daysAgo: 20, capacity: 5000)
        try write("BDC_Daily_version3.3_2026-12-08_02:39:06.csv", daysAgo: 1, capacity: 5757)
        try write("BDC_SBC_version3.3_2026-12-18_06:27:23.csv", daysAgo: 0, capacity: 1)
        #expect(reader.dailyAverageCapacity() == 5757)
        let missing = SystemProfilerBatteryHealthReader(shell: StubShell(output: "", exitCode: 1),
                                                        logDirectory: dir.appendingPathComponent("none"))
        #expect(missing.dailyAverageCapacity() == nil)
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
