// SPDX-License-Identifier: GPL-3.0-only
import Testing
import LeanDomain
import LeanTestSupport
@testable import LeanFeatures

struct CleanerAndMemoryTests {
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

    @Test @MainActor func memoryReclaimUsesOnlyTheFixedHelperCommand() async {
        let results: [(Int32, MemoryReclaimManager.State)] = [
            (0, .completed), (1, .failed)
        ]
        for (code, state) in results {
            let helper = FakeHelperGateway { _ in ("", code) }
            let manager = MemoryReclaimManager(helper: helper)
            await manager.reclaim()
            #expect(manager.state == state)
            #expect(helper.commands == [.purgeMemoryCache])
        }
    }

    @Test @MainActor func cpuDoesNotReplaceTheLastValueWhenTicksHaveNotAdvanced() {
        let initial = [SystemCoreTicks(user: 20, sys: 10, idle: 70, nice: 0)]
        let later = [SystemCoreTicks(user: 25, sys: 15, idle: 80, nice: 0)]
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: initial) == nil)
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: later) == 50)
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: []) == nil)
    }
}
