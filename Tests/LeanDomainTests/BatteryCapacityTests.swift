// SPDX-License-Identifier: GPL-3.0-only
import Testing
import Foundation
import LeanDomain

@Suite("Battery capacity")
struct BatteryCapacityTests {
    // Values from a MacBook Pro whose System Settings shows "Maximum Capacity 95%".
    private let measured = BatteryCapacity(design: 6249, fullCharge: 5879, nominal: 6031)

    @Test func prefersTheFigureMacOSShows() {
        var capacity = measured
        capacity.systemPercent = 95
        #expect(capacity.healthPercent == 95)
        #expect(!capacity.isEstimate)
        #expect(capacity.wearPercent == 5)
        #expect(capacity.lostMilliampHours == 312)
    }

    @Test func estimatesFromTheNominalCapacityWithoutIt() {
        #expect(measured.healthPercent == 97)
        #expect(measured.isEstimate)
        #expect(BatteryCapacity(design: 6249, fullCharge: 5879).healthPercent == 94)
    }

    @Test func aNewBatteryCanExceedOneHundredPercentWithNoWear() {
        let capacity = BatteryCapacity(design: 5000, nominal: 5150)
        #expect(capacity.healthPercent == 103)
        #expect(capacity.wearPercent == 0)
        #expect(capacity.lostMilliampHours == 0)
    }

    @Test func hasNoHealthWithoutADesignCapacity() {
        #expect(BatteryCapacity(fullCharge: 5879, nominal: 6031).healthPercent == nil)
        #expect(BatteryCapacity(design: 0, nominal: 6031).healthPercent == nil)
        #expect(!BatteryCapacity().isEstimate)
    }

    @Test func parsesSystemProfiler() {
        let json = #"""
        {"SPPowerDataType":[{"_name":"spbattery_information","sppower_battery_health_info":{
          "sppower_battery_cycle_count":173,"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"95%"}},
          {"_name":"sppower_ac_charger_information"}]}
        """#
        #expect(BatteryCapacity.maximumCapacity(fromSystemProfilerJSON: Data(json.utf8)) == 95)
    }

    @Test func rejectsMissingOrInvalidSystemProfilerValues() {
        let noBattery = #"{"SPPowerDataType":[{"_name":"sppower_ac_charger_information"}]}"#
        let garbage = #"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":"n/a"}}]}"#
        let zero = #"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":"0%"}}]}"#
        for text in [noBattery, garbage, zero, "not json", ""] {
            #expect(BatteryCapacity.maximumCapacity(fromSystemProfilerJSON: Data(text.utf8)) == nil)
        }
    }
}
