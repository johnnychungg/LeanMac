// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
import LeanDomain
@testable import LeanFeatures

@MainActor
@Suite("ErrorReporter", .serialized)
struct ErrorReporterTests {
    final class RecordingUploader: ReportUploading, @unchecked Sendable {
        private let lock = NSLock()
        private var sent: [ReportPayload] = []
        var answer: ReportUploadResult = .accepted(id: "srv-1")
        func upload(_ payload: ReportPayload) async -> ReportUploadResult { record(payload) }
        private func record(_ payload: ReportPayload) -> ReportUploadResult {
            lock.lock(); defer { lock.unlock() }
            sent.append(payload)
            return answer
        }
        var payloads: [ReportPayload] { lock.lock(); defer { lock.unlock() }; return sent }
    }

    struct FixedCrashes: CrashReportSource {
        let files: [CrashFile]
        func crashes(since date: Date) -> [CrashFile] { files.filter { $0.date > date } }
    }

    private struct Harness {
        let reporter: ErrorReporter
        let uploader: RecordingUploader
        let queue: ReportQueue
        let root: URL
    }

    private func harness(crashes: [CrashFile] = [], enabled: Bool = true) throws -> Harness {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let log = root.appendingPathComponent("leanmac.log")
        try Data("[t] Screenshot saved to /Users/jane/Desktop/a.png\n[t] Adapter command failed (3)\n".utf8).write(to: log)
        let uploader = RecordingUploader()
        let queue = ReportQueue(directory: root.appendingPathComponent("queue"))
        let env = ReportEnvironment(appVersion: "1.7.0", appBuild: 29, osVersion: "15.2.0", model: "Mac15,6", arch: "arm64",
                                    locale: "en_US", redactor: LogRedactor(homeDirectory: "/Users/jane", identifiers: ["jane"]),
                                    logFiles: [root.appendingPathComponent("leanmac.log.1"), log])
        let services = ReportingServices(uploader: uploader, crashSources: [FixedCrashes(files: crashes)], queue: queue,
                                         environment: env, isEnabled: enabled)
        let defaults = UserDefaults(suiteName: "ErrorReporterTests-\(UUID().uuidString)")!
        return Harness(reporter: ErrorReporter(defaults: defaults, services: services), uploader: uploader, queue: queue, root: root)
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 where !condition() { try? await Task.sleep(nanoseconds: 20_000_000) }
        return condition()
    }

    @Test func automaticReportingIsOnByDefault() throws {
        let h = try harness()
        defer { try? FileManager.default.removeItem(at: h.root) }
        #expect(h.reporter.isAutomaticEnabled)
        #expect(UUID(uuidString: h.reporter.installId) != nil)
        #expect(h.reporter.installId == h.reporter.installId)
    }

    @Test func userReportIsSentWithTheRedactedLogAndImages() async throws {
        let h = try harness()
        defer { try? FileManager.default.removeItem(at: h.root) }
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]); png.append(Data(count: 16))
        let result = await h.reporter.submitUserReport(title: "", description: "Brightness keys stop working",
                                                       images: [ReportImage(data: png)!])
        #expect(result == .sent(id: "srv-1"))
        let sent = try #require(h.uploader.payloads.first)
        #expect(sent.report.kind == .user)
        #expect(sent.report.title == "Brightness keys stop working")
        #expect(sent.report.app.version == "1.7.0")
        #expect(sent.images.count == 1)
        #expect(sent.log != nil)
        #expect(h.queue.count == 0)
        let preview = await h.reporter.previewLog()
        #expect(preview.contains("~/Desktop/a.png"))
        #expect(!preview.contains("jane"))
    }

    @Test func userReportStaysQueuedWhenTheServerIsDown() async throws {
        let h = try harness()
        defer { try? FileManager.default.removeItem(at: h.root) }
        h.uploader.answer = .retryLater(after: nil)
        let result = await h.reporter.submitUserReport(title: "t", description: "Something broke here", images: [])
        #expect(result == .queued)
        #expect(h.queue.count == 1)
    }

    @Test func crashesFromEarlierRunsAreReportedOnceEach() async throws {
        let ips = """
        {"app_version":"1.6.6"}
        {
          "procPath" : "/Users/jane/Applications/LeanMac.app/Contents/MacOS/LeanMac",
          "exception" : {"type" : "EXC_BAD_ACCESS", "signal" : "SIGSEGV"},
          "threads" : [{"triggered" : true, "frames" : []}]
        }
        """
        let crash = CrashFile(name: "LeanMac-x.ips", date: Date().addingTimeInterval(-60), text: ips)
        let h = try harness(crashes: [crash])
        defer { try? FileManager.default.removeItem(at: h.root) }
        await h.reporter.scanForCrashes()
        #expect(h.queue.count == 1)
        h.reporter.flush()
        #expect(await waitUntil { h.queue.count == 0 })
        let sent = try #require(h.uploader.payloads.first)
        #expect(sent.report.kind == .crash)
        #expect(sent.report.signature?.hasPrefix("crash:EXC_BAD_ACCESS:") == true)
        #expect(sent.details?.contains("/Users/jane") == false)
        await h.reporter.scanForCrashes()     // the same crash is never picked up twice
        #expect(h.queue.count == 0)
    }

    @Test func turningAutomaticReportsOffStopsCrashAndErrorReports() async throws {
        let crash = CrashFile(name: "LeanMac-x.ips", date: Date().addingTimeInterval(-60), text: "{}")
        let h = try harness(crashes: [crash])
        defer { try? FileManager.default.removeItem(at: h.root) }
        h.reporter.isAutomaticEnabled = false
        await h.reporter.scanForCrashes()
        await h.reporter.recordError(signature: "x", title: "t", message: "m", details: nil)
        #expect(h.queue.count == 0)
    }

    @Test func repeatedErrorsAreThrottled() async throws {
        let h = try harness()
        defer { try? FileManager.default.removeItem(at: h.root) }
        h.uploader.answer = .retryLater(after: nil)
        let now = Date()
        await h.reporter.recordError(signature: "battery.adapter-command", title: "t", message: "m /Users/jane", details: nil, now: now)
        await h.reporter.recordError(signature: "battery.adapter-command", title: "t", message: "m", details: nil, now: now.addingTimeInterval(5))
        #expect(h.queue.count == 1)
        #expect(h.queue.due(now: now.addingTimeInterval(1e5)).first?.payload.report.message == "m ~")
    }

    @Test func rejectedReportsAreDroppedAndFailuresBackOff() async throws {
        let h = try harness()
        defer { try? FileManager.default.removeItem(at: h.root) }
        h.uploader.answer = .rejected(status: 400)
        await h.reporter.recordError(signature: "a", title: "t", message: "m", details: nil)
        #expect(await waitUntil { h.queue.count == 0 })
        #expect(ErrorReporter.backoff(attempt: 0) == 300)
        #expect(ErrorReporter.backoff(attempt: 20) == 12 * 3600)
    }

    @Test func contributorBuildsSendNothing() async throws {
        let h = try harness(enabled: false)
        defer { try? FileManager.default.removeItem(at: h.root) }
        await h.reporter.recordError(signature: "a", title: "t", message: "m", details: nil)
        let result = await h.reporter.submitUserReport(title: "t", description: "Something broke here", images: [])
        #expect(result == .failed)
        #expect(h.uploader.payloads.isEmpty)
    }

    @Test func switchingOffDeletesWaitingAutomaticReportsButKeepsUserReports() async throws {
        let h = try harness()
        defer { try? FileManager.default.removeItem(at: h.root) }
        h.uploader.answer = .retryLater(after: nil)
        await h.reporter.recordError(signature: "a", title: "t", message: "m", details: nil)
        _ = await h.reporter.submitUserReport(title: "t", description: "Something broke here", images: [])
        #expect(await waitUntil { h.queue.count == 2 })
        h.reporter.isAutomaticEnabled = false
        #expect(h.queue.items().map(\.payload.report.kind) == [.user])
        #expect(h.reporter.pendingCount == 1)
    }
}
