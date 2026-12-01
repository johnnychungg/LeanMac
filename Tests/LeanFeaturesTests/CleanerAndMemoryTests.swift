// SPDX-License-Identifier: GPL-3.0-only
import Foundation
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

    @Test @MainActor func oneOptimizationRunReportsBothOperations() async {
        for code: Int32 in [0, 1] {
            let helper = FakeHelperGateway { _ in ("", code) }
            let manager = MacOptimizationManager(helper: helper)
            let reports = SystemCleanerManager.ReportCleanup(moved: 3, failed: 1)
            await manager.run {
                #expect(helper.commands.isEmpty)
                return reports
            }
            #expect(manager.state == .finished(.init(reports: reports, clearedMemoryCache: code == 0)))
            #expect(helper.commands == [.purgeMemoryCache])
        }
    }

    @Test func diagnosticSweepTargetsOnlyOldRegularReports() throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: directory) }
        let old = directory.appendingPathComponent("old.ips")
        let fresh = directory.appendingPathComponent("fresh.crash")
        let note = directory.appendingPathComponent("unrelated.txt")
        let linked = directory.appendingPathComponent("linked.ips")
        let cutoff = Date().addingTimeInterval(-60)
        for file in [old, fresh, note] { try Data().write(to: file) }
        for aged in [old, note] { try fm.setAttributes([.modificationDate: cutoff.addingTimeInterval(-60)], ofItemAtPath: aged.path) }
        try fm.createSymbolicLink(at: linked, withDestinationURL: old)

        #expect(SystemCleanerManager.isOldDiagnosticReport(old, cutoff: cutoff))
        #expect(!SystemCleanerManager.isOldDiagnosticReport(fresh, cutoff: cutoff))
        #expect(!SystemCleanerManager.isOldDiagnosticReport(note, cutoff: cutoff))
        #expect(!SystemCleanerManager.isOldDiagnosticReport(linked, cutoff: cutoff))
    }

    @Test @MainActor func cpuDoesNotReplaceTheLastValueWhenTicksHaveNotAdvanced() {
        let initial = [SystemCoreTicks(user: 20, sys: 10, idle: 70, nice: 0)]
        let later = [SystemCoreTicks(user: 25, sys: 15, idle: 80, nice: 0)]
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: initial) == nil)
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: later) == 50)
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: []) == nil)
    }
}
