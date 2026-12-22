// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
import LeanDomain

@Suite("MetricHistory")
struct MetricHistoryTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func after(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    @Test func keepsTheNewestValuesUpToItsCapacity() {
        var history = MetricHistory()
        for index in 0..<(MetricHistory.capacity + 5) { history.record(Double(index), at: after(Double(index) * 2.5)) }
        #expect(history.values.count == MetricHistory.capacity)
        #expect(history.values.first == 5)
        #expect(history.values.last == Double(MetricHistory.capacity + 4))
    }

    @Test func keepsValuesOverAShortPauseOnly() {
        var history = MetricHistory()
        history.record(10, at: start)
        history.record(20, at: after(2.5))
        history.record(30, at: after(120))
        #expect(history.values == [10, 20, 30])
        history.record(40, at: after(120 + MetricHistory.maximumGap + 1))
        #expect(history.values == [40])
    }

    @Test func mergesSamplesTakenTogether() {
        var history = MetricHistory()
        history.record(10, at: start)
        history.record(12, at: after(0.2))
        history.record(20, at: after(2.5))
        #expect(history.values == [12, 20])
    }

    @Test func ignoresInvalidValuesAndAveragesRecentOnes() {
        var history = MetricHistory()
        #expect(history.recentAverage() == nil)
        history.record(.nan, at: start)
        #expect(history.values.isEmpty)
        for (index, value) in [90.0, 10, 10, 10, 90].enumerated() { history.record(value, at: after(Double(index) * 2.5)) }
        #expect(history.recentAverage(4) == 30)
    }

    @Test func batteryLevelsHoldUntilTheNextEntry() {
        func entry(_ percent: Int, _ seconds: Double) -> BatteryHistoryEntry {
            BatteryHistoryEntry(date: after(seconds), status: .init(percent: percent, limit: nil, pluggedIn: false,
                                                                    charging: false, adapterWatts: 0, failed: false))
        }
        #expect(BatteryHistoryEntry.levels([], now: start).isEmpty)
        #expect(BatteryHistoryEntry.levels([entry(80, 0), entry(60, 50)], now: after(100), count: 5) == [80, 80, 60, 60, 60])
    }
}
