// SPDX-License-Identifier: GPL-3.0-only
import Testing
import Foundation
import LeanDomain

@Suite("Battery capacity")
struct BatteryCapacityTests {
    // Values from a MacBook Pro whose System Settings shows "Maximum Capacity 95%".
    private let live = BatteryCapacity(design: 6249, fullCharge: 5810, nominal: 5962, systemPercent: 95)

    @Test func usesTheDailyLogForEveryFigure() {
        var capacity = live
        capacity.dailyAverage = 5757
        #expect(capacity.current == 5757)
        #expect(capacity.healthPercent == 92)
        #expect(capacity.wearPercent == 8)
        #expect(!capacity.isEstimate)
    }

    @Test func fallsBackToTheLiveReading() {
        #expect(live.current == 5810)
        #expect(live.healthPercent == 93)
        #expect(live.isEstimate)
        #expect(BatteryCapacity(design: 6249, nominal: 5962).healthPercent == 95)
        // Without any mAh value only macOS's percentage is left.
        #expect(BatteryCapacity(systemPercent: 95).healthPercent == 95)
    }

    @Test func ignoresADailyFigureThatCannotBelongToTheBattery() {
        for value in [12, 20_000] {
            var capacity = live
            capacity.dailyAverage = value
            #expect(capacity.current == 5810)
            #expect(capacity.isEstimate)
        }
    }

    @Test func readsTheNewestDailyLogEntry() {
        let now = ISO8601DateFormatter().date(from: "2026-12-22T05:00:00Z")!
        let newer = """
        TimeStamp,BatteryIndex,Qmax0,CycleCount,ChargingVoltage,TimeAtHighSoc,NominalChargeCapacity
        2026-12-20 14:48:09,0,6494,175,4300,00ff,5755
        2026-12-21 02:48:09,0,6494,175,4300,00ff,5757
        2026-12-21 14:48:09,0,6494,175
        TimeStamp,BatteryIndex,Qmax0,CycleCount,ChargingVoltage,TimeAtHighSoc,NominalChargeCapacity
        2026-12-21 15:00:00,0,6494,175,4300,00ff,0
        """
        let older = "TimeStamp,NominalChargeCapacity\r\n2026-12-01 02:00:00,5746\r\n"
        #expect(BatteryCapacity.dailyAverage(fromLogs: [newer, older], now: now) == 5757)
        #expect(BatteryCapacity.dailyAverage(fromLogs: [older, newer], now: now) == 5757)
        #expect(BatteryCapacity.dailyAverage(fromLogs: [older], now: now) == 5746)
        #expect(BatteryCapacity.dailyAverage(fromLogs: [older], now: now.addingTimeInterval(40 * 86400)) == nil)
        #expect(BatteryCapacity.dailyAverage(fromLogs: ["", "a,b\n1,2", "TimeStamp,NominalChargeCapacity\nx,y"], now: now) == nil)
    }

    @Test func aNewBatteryCanExceedOneHundredPercentWithNoWear() {
        let capacity = BatteryCapacity(design: 5000, nominal: 5150)
        #expect(capacity.healthPercent == 103)
        #expect(capacity.wearPercent == 0)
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
