// SPDX-License-Identifier: GPL-3.0-only
import Testing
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

    @Test @MainActor func memoryReclaimReportsSuccessCancelAndFailure() async {
        let results: [(String, Int32, MemoryReclaimManager.State)] = [
            ("completed\n", 0, .completed), ("cancelled", 0, .idle), ("", 1, .failed)
        ]
        for (output, code, state) in results {
            let runner = FakeShellRunner { _ in (output, code) }
            let manager = MemoryReclaimManager(runner: runner)
            await manager.reclaim()
            #expect(manager.state == state)
            #expect(runner.commands.count == 1)
            #expect(runner.commands.first?.contains("/usr/sbin/purge") == true)
        }
    }
}
