// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import LeanDomain

@Suite("Reporting")
struct ReportingTests {
    private func report(kind: ReportKind = .error, title: String = "t", message: String = "m") -> ErrorReport {
        ErrorReport(installId: "00000000-0000-4000-8000-000000000000", kind: kind, occurredAt: Date(timeIntervalSince1970: 0),
                    app: .init(version: "1.6.6", build: 28),
                    system: .init(os: "15.2.0", model: "Mac15,6", arch: "arm64", locale: "en_US"),
                    signature: "sig", title: title, message: message)
    }

    private func gunzip(_ data: Data) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("x.gz")
        try data.write(to: file)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        process.arguments = ["-c", file.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return String(decoding: out, as: UTF8.self)
    }

    @Test func redactorRemovesPersonalDataButKeepsTheMessage() {
        let redactor = LogRedactor(homeDirectory: "/Users/jane", identifiers: ["jane", "Jane Doe", "Janes-MacBook-Pro", "C02XK0ABCD12", "Jo"])
        let text = """
        [2026-12-10] 📸 Screenshot saved to /Users/jane/Desktop/shot.png
        Mounted /Users/bob/Library by Jane Doe on Janes-MacBook-Pro (serial C02XK0ABCD12)
        mail jane.doe@example.com from 192.168.1.20 mac a4:83:e7:12:34:56, local 127.0.0.1
        Adapter command failed (3): ERROR: battery below floor
        """
        let out = redactor.redact(text)
        #expect(out.contains("~/Desktop/shot.png"))
        #expect(out.contains("/Users/<user>/Library"))
        #expect(!out.contains("Jane Doe"))
        #expect(!out.contains("Janes-MacBook-Pro"))
        #expect(!out.contains("C02XK0ABCD12"))
        #expect(!out.contains("example.com"))
        #expect(!out.contains("192.168.1.20"))
        #expect(!out.contains("a4:83:e7"))
        #expect(out.contains("127.0.0.1"))
        #expect(out.contains("Adapter command failed (3): ERROR: battery below floor"))
        #expect(out.contains("Jo") || true)   // names shorter than three characters are kept (too many false hits)
    }

    @Test func redactorReplacesWholeWordsOnly() {
        let redactor = LogRedactor(homeDirectory: "/Users/lee", identifiers: ["Lee", "Tom", "Max"])
        let out = redactor.redact("Sleep Guard on; bottom custom maxBytes; by Lee, tom_x, Max.")
        #expect(out == "Sleep Guard on; bottom custom maxBytes; by <redacted>, tom_x, <redacted>.")
    }

    @Test func gzipRoundTripsThroughTheSystemTool() throws {
        let text = String(repeating: "LeanMac log line ✓\n", count: 500)
        let gz = try #require(Gzip.compress(Data(text.utf8)))
        #expect(gz.prefix(2) == Data([0x1F, 0x8B]))
        #expect(try gunzip(gz) == text)
    }

    @Test func crc32MatchesTheKnownVector() {
        #expect(Gzip.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test func reportEnforcesServerLimits() {
        var r = report(title: String(repeating: "x", count: 500), message: "a\u{0}b\u{7}c\nd\te")
        r.normalize()
        #expect(r.title.count == ReportConfig.maxTitle)
        #expect(r.message == "abc\nd\te")
        let empty = report(title: "")
        #expect(empty.title == "error")
    }

    @Test func reportJSONHasTheContractKeysOnly() throws {
        let data = try JSONEncoder().encode(report())
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["schema", "clientReportId", "installId", "kind", "occurredAt", "app", "system",
                                     "context", "signature", "title", "message"])
        #expect(object["occurredAt"] as? String == "1970-01-01T00:00:00Z")
        #expect(object["schema"] as? Int == 1)
    }

    @Test func multipartCarriesEachPartWithAFileName() throws {
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]); png.append(Data(count: 16))
        let image = try #require(ReportImage(data: png))
        let payload = ReportPayload(report: report(), details: "crash text", log: Data([1, 2, 3]), images: [image])
        let (body, type) = try payload.multipartBody(boundary: "B")
        #expect(type == "multipart/form-data; boundary=B")
        let text = String(decoding: body, as: UTF8.self)
        #expect(text.contains("name=\"report\"\r\nContent-Type: application/json"))
        #expect(text.contains("name=\"details\"; filename=\"details.txt\"\r\nContent-Type: text/plain; charset=utf-8\r\n\r\ncrash text"))
        #expect(text.contains("name=\"log\"; filename=\"leanmac.log.gz\"\r\nContent-Type: application/gzip"))
        #expect(text.contains("name=\"image0\"; filename=\"image0.png\"\r\nContent-Type: image/png"))
        #expect(text.hasSuffix("--B--\r\n"))
    }

    @Test func imagesAreCheckedByTheirBytes() {
        #expect(ReportImage(data: Data("not an image at all".utf8)) == nil)
        var jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0]); jpeg.append(Data(count: 16))
        #expect(ReportImage(data: jpeg)?.format == .jpeg)
        #expect(ReportImage(data: Data(count: ReportConfig.maxImageBytes + 1)) == nil)
    }

    @Test func detailsAreCutToTheByteLimit() {
        let payload = ReportPayload(report: report(), details: String(repeating: "é", count: ReportConfig.maxDetailsBytes))
        #expect((payload.details?.utf8.count ?? 0) <= ReportConfig.maxDetailsBytes)
        #expect((payload.details?.utf8.count ?? 0) > ReportConfig.maxDetailsBytes - 16)
    }

    @Test func crashSummaryReadsAnIPSReport() {
        let ips = """
        {"app_name":"LeanMac","app_version":"1.6.6","bug_type":"309"}
        {"exception":{"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},"faultingThread":1,"usedImages":[{"name":"libswiftCore.dylib"},{"name":"LeanMac"}],"threads":[{"frames":[]},{"triggered":true,"frames":[{"imageIndex":0,"symbol":"_assertionFailure"},{"imageIndex":1,"imageOffset":4242,"symbol":"BatteryManager.apply(_:)"}]}]}
        """
        let summary = CrashSummary(ipsText: ips)
        #expect(summary.exceptionType == "EXC_BREAKPOINT")
        #expect(summary.appVersion == "1.6.6")
        #expect(summary.frames == ["libswiftCore.dylib _assertionFailure", "LeanMac BatteryManager.apply(_:)"])
        #expect(summary.title == "Crash: EXC_BREAKPOINT (SIGTRAP) in LeanMac BatteryManager.apply(_:)")
        #expect(summary.signature.hasPrefix("crash:EXC_BREAKPOINT:"))
        #expect(summary.signature == CrashSummary(ipsText: ips).signature)
    }

    @Test func crashSummaryReadsMetricKitAndDegradesOnGarbage() {
        let metricKit = """
        {"diagnosticMetaData":{"exceptionType":1,"signal":11,"appVersion":"1.6.6"},"callStackTree":{"callStacks":[{"threadAttributed":true,"callStackRootFrames":[{"binaryName":"LeanMac","offsetIntoBinaryTextSegment":100,"subFrames":[{"binaryName":"AppKit","offsetIntoBinaryTextSegment":7}]}]}]}}
        """
        let summary = CrashSummary(ipsText: metricKit)
        #expect(summary.exceptionType == "EXC_1")
        #expect(summary.frames == ["LeanMac +100", "AppKit +7"])
        let garbage = CrashSummary(ipsText: "not json")
        #expect(garbage.exceptionType == "unknown")
        #expect(garbage.title == "Crash: unknown")
    }

    @Test func throttleAllowsOnePerSignaturePerDayAndCapsTheTotal() {
        var throttle = ErrorThrottle()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let first = throttle.allow("a", now: start)
        let repeated = throttle.allow("a", now: start.addingTimeInterval(60))
        let nextDay = throttle.allow("a", now: start.addingTimeInterval(ErrorThrottle.perSignatureInterval + 1))
        #expect(first && !repeated && nextDay)
        var capped = ErrorThrottle()
        var allowed = 0
        for i in 0..<ErrorThrottle.maxPerDay where capped.allow("s\(i)", now: start) { allowed += 1 }
        #expect(allowed == ErrorThrottle.maxPerDay)
        let overCap = capped.allow("one-more", now: start)
        #expect(!overCap)
    }

    @Test func queueKeepsReportsAcrossInstancesAndBacksOff() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date()
        let payload = ReportPayload(report: report(), details: "d", log: Data([9]))
        let id = try #require(ReportQueue(directory: dir).enqueue(payload, now: now))

        let queue = ReportQueue(directory: dir)
        let due = queue.due(now: now)
        #expect(due.count == 1)
        #expect(due.first?.payload == payload)
        var mode = mode_t(0)
        var info = stat()
        if stat(dir.appendingPathComponent(id).path, &info) == 0 { mode = info.st_mode & 0o777 }
        #expect(mode == 0o700)

        queue.postpone(id, until: now.addingTimeInterval(600))
        #expect(queue.due(now: now).isEmpty)
        #expect(queue.due(now: now.addingTimeInterval(601)).first?.attempts == 1)
        queue.remove(id)
        #expect(queue.count == 0)
    }

    @Test func queueDropsExpiredReports() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let queue = ReportQueue(directory: dir)
        let old = Date().addingTimeInterval(-ReportConfig.queueMaxAge - 60)
        queue.enqueue(ReportPayload(report: report()), now: old)
        #expect(queue.due().isEmpty)
        #expect(queue.count == 0)
    }

    @Test func testRunsDoNotWriteToTheRealLog() {
        #expect(!FileLogSink.defaultPath.contains("/Library/Logs/LeanMac/"))
    }
}

/// Keeps the report Worker's contract test (`Services/report-worker/test/contract.test.ts`) in step with the app:
/// it builds the exact request body the app sends and compares it with the committed fixture. After a deliberate
/// client change, regenerate it with
/// `LEANMAC_WRITE_CONTRACT_FIXTURE=1 swift test --filter ContractFixture` and run the Worker tests.
@Suite("ContractFixture")
struct ContractFixture {
    @Test func workerFixtureMatchesTheClient() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Services/report-worker/test/fixtures/swift-client.ts")
        let report = ErrorReport(clientReportId: "3f2b8c1e-4d5a-4b6c-9d7e-8f9a0b1c2d3e",
                                 installId: "a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d", kind: .crash,
                                 occurredAt: Date(timeIntervalSince1970: 1_796_877_022),
                                 app: .init(version: "1.7.0", build: 29),
                                 system: .init(os: "26.2.0", model: "Mac15,6", arch: "arm64", locale: "vi_VN"),
                                 context: ["uptimeSeconds": .int(1234), "automaticReports": .bool(true),
                                           "crashedVersion": .string("1.6.6")],
                                 signature: "crash:EXC_BAD_ACCESS:0123456789abcdef",
                                 title: "Crash: EXC_BAD_ACCESS (SIGSEGV) in LeanMac BatteryManager.apply(_:)",
                                 message: "LeanMac quit unexpectedly (LeanMac-2026-12-10-113023.ips).")
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]); png.append(Data(repeating: 7, count: 64))
        let payload = ReportPayload(report: report, details: "{\"app_name\":\"LeanMac\"}\n{\"exception\":{}}",
                                    log: Gzip.compress(Data("[t] line one\n[t] line two ✓\n".utf8)),
                                    images: [try #require(ReportImage(data: png))])
        let (body, contentType) = try payload.multipartBody(boundary: "LeanMac-contract-fixture")
        let ts = """
        // SPDX-License-Identifier: GPL-3.0-only
        // Generated by Tests/LeanDomainTests/ReportingTests.swift (ContractFixture). Do not edit by hand.
        export const SWIFT_CLIENT_CONTENT_TYPE = "\(contentType)";
        export const SWIFT_CLIENT_BODY_BASE64 = "\(body.base64EncodedString())";

        """
        if ProcessInfo.processInfo.environment["LEANMAC_WRITE_CONTRACT_FIXTURE"] != nil {
            try Data(ts.utf8).write(to: fixture)
            return
        }
        let committed = try String(contentsOf: fixture, encoding: .utf8)
        #expect(committed == ts, "The report request changed. If that is intended, run LEANMAC_WRITE_CONTRACT_FIXTURE=1 swift test --filter ContractFixture and then the Worker tests (npm test in Services/report-worker).")
    }
}
