// SPDX-License-Identifier: GPL-3.0-only
import Testing
import LeanDomain
@testable import LeanFeatures

struct CleanerAndMonitorTests {
    @Test func finderTrashSummaryHandlesLargeTotalsAndUnknownSizes() throws {
        let large = try #require(SystemCleanerManager.parseFinderTrashSummary("53\n2,760136769E+9"))
        #expect(large.count == 53)
        #expect(large.bytes == 2_760_136_769)
        let unavailableSize = try #require(SystemCleanerManager.parseFinderTrashSummary("53"))
        #expect(unavailableSize.count == 53)
        #expect(unavailableSize.bytes == nil)
        let empty = try #require(SystemCleanerManager.parseFinderTrashSummary("0\n0.0"))
        #expect(empty.count == 0)
        #expect(empty.bytes == 0)
        #expect(SystemCleanerManager.parseFinderTrashSummary("") == nil)
    }

    @Test @MainActor func cpuDoesNotReplaceTheLastValueWhenTicksHaveNotAdvanced() {
        let initial = [SystemCoreTicks(user: 20, sys: 10, idle: 70, nice: 0)]
        let later = [SystemCoreTicks(user: 25, sys: 15, idle: 80, nice: 0)]
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: initial) == nil)
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: later) == 50)
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: []) == nil)
    }
}
