// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import LeanPlatform
import LeanDomain

@Suite("Reporting platform")
struct ReportingPlatformTests {
    @Test func onlyTheReportHostOverHTTPSIsAllowed() {
        #expect(URLSessionReportUploader.isAllowed(ReportConfig.endpoint))
        #expect(!URLSessionReportUploader.isAllowed(URL(string: "http://leanmac-report.johnnychung.vip/v1/reports")!))
        #expect(!URLSessionReportUploader.isAllowed(URL(string: "https://evil.example/v1/reports")!))
        #expect(!URLSessionReportUploader.isAllowed(URL(string: "https://leanmac-report.johnnychung.vip:8443/v1/reports")!))
        #expect(!URLSessionReportUploader.isAllowed(URL(string: "https://user@leanmac-report.johnnychung.vip/v1/reports")!))
    }

    @Test func serverAnswersMapToQueueActions() {
        #expect(URLSessionReportUploader.interpret(status: 202, body: Data(#"{"id":"r1"}"#.utf8), retryAfter: nil) == .accepted(id: "r1"))
        #expect(URLSessionReportUploader.interpret(status: 200, body: Data(#"{"id":"r1"}"#.utf8), retryAfter: nil) == .accepted(id: "r1"))
        #expect(URLSessionReportUploader.interpret(status: 429, body: Data(), retryAfter: "120") == .retryLater(after: 120))
        #expect(URLSessionReportUploader.interpret(status: 503, body: Data(), retryAfter: nil) == .retryLater(after: nil))
        #expect(URLSessionReportUploader.interpret(status: 400, body: Data(), retryAfter: nil) == .rejected(status: 400))
        #expect(URLSessionReportUploader.interpret(status: 413, body: Data(), retryAfter: nil) == .rejected(status: 413))
    }

    @Test func diagnosticReportsSourceFindsOnlyNewLeanMacReports() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cutoff = Date()
        let old = dir.appendingPathComponent("LeanMac-2026-12-01-101010.ips")
        try Data("old".utf8).write(to: old)
        try FileManager.default.setAttributes([.modificationDate: cutoff.addingTimeInterval(-3600)], ofItemAtPath: old.path)
        try Data("new".utf8).write(to: dir.appendingPathComponent("LeanMac-2026-12-10-101010.ips"))
        try Data("other app".utf8).write(to: dir.appendingPathComponent("Safari-2026-12-10-101010.ips"))
        try Data("not a report".utf8).write(to: dir.appendingPathComponent("LeanMac-notes.txt"))

        let found = DiagnosticReportsCrashSource(directory: dir).crashes(since: cutoff.addingTimeInterval(-60))
        #expect(found.map(\.name) == ["LeanMac-2026-12-10-101010.ips"])
        #expect(found.first?.text == "new")
    }

    @Test func environmentDescribesThisMac() {
        let env = SystemReportEnvironment.make()
        #expect(!env.model.isEmpty)
        #expect(env.arch == "arm64" || env.arch == "x86_64")
        #expect(env.redactor.identifiers.contains(NSUserName()) || NSUserName().count < 3)
        #expect(env.logFiles.count == 2)
    }
}
