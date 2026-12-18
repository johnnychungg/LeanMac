// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Combine
import LeanDomain

/// Collects crash and error reports and sends them to the LeanMac report server (ADR 0006).
///
/// - Crashes and unexpected errors are reported automatically unless the user turns that off in Settings → Diagnostics.
/// - Reports the user writes are always sent, because the user asked for it.
/// - Everything goes through a local outbox first, so a crash, a quit or a missing connection never loses a report.
@MainActor
public final class ErrorReporter: ObservableObject {
    public static let shared = ErrorReporter()

    static let automaticKey = "reporting_automatic_enabled"
    static let installIdKey = "reporting_install_id"
    static let lastCrashScanKey = "reporting_last_crash_scan"
    static let throttleKey = "reporting_error_throttle"
    static let noticeKey = "reporting_notice_shown"
    /// On the very first run, crashes from this far back are still reported.
    static let firstScanLookback: TimeInterval = 7 * 24 * 3600
    static let flushInterval: TimeInterval = 3600

    @Published public var isAutomaticEnabled: Bool {
        didSet {
            defaults.set(isAutomaticEnabled, forKey: Self.automaticKey)
            // Off means off: crash and error reports that are still waiting are deleted, not sent later.
            if !isAutomaticEnabled { purgeAutomaticReports() }
        }
    }
    @Published public private(set) var pendingCount = 0

    private let defaults: UserDefaults
    private var servicesOverride: ReportingServices?
    private var services: ReportingServices { servicesOverride ?? ReportingServices.current }
    private var isFlushing = false
    private var timer: Timer?
    private var throttle: ErrorThrottle

    init(defaults: UserDefaults = .standard, services: ReportingServices? = nil) {
        self.defaults = defaults
        self.servicesOverride = services
        isAutomaticEnabled = defaults.object(forKey: Self.automaticKey) as? Bool ?? true
        throttle = defaults.data(forKey: Self.throttleKey).flatMap { try? JSONDecoder().decode(ErrorThrottle.self, from: $0) } ?? ErrorThrottle()
    }

    /// A random identifier for this installation. It is only used to rate-limit reports and to group them;
    /// it is never sent with update checks.
    public var installId: String {
        if let id = defaults.string(forKey: Self.installIdKey), UUID(uuidString: id) != nil { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: Self.installIdKey)
        return id
    }

    public var isAvailableInThisBuild: Bool { services.isEnabled }

    /// Called right at launch: queues crash reports from earlier runs, so even a copy that crashes again within
    /// seconds gets its reports out on a later launch. The reading and compression run off the main thread.
    public func collectCrashesAtLaunch() {
        guard services.isEnabled else { return }
        AppErrors.recorder = MainActorErrorRecorder()
        Task { await scanForCrashes() }
    }

    /// Called a little after launch: shows the one-time notice and starts sending.
    public func start() {
        guard services.isEnabled else { return }
        AppErrors.recorder = MainActorErrorRecorder()
        showNoticeOnce()
        refreshPending()
        flush()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.flushInterval, repeats: true) { _ in
            Task { @MainActor in ErrorReporter.shared.flush() }
        }
    }

    // MARK: - Automatic reports

    func scanForCrashes(now: Date = Date()) async {
        let since = defaults.object(forKey: Self.lastCrashScanKey) as? Date ?? now.addingTimeInterval(-Self.firstScanLookback)
        defaults.set(now, forKey: Self.lastCrashScanKey)
        guard isAutomaticEnabled else { return }
        var reports: [(CrashFile, ErrorReport)] = []
        for crash in services.crashSources.flatMap({ $0.crashes(since: since) }).sorted(by: { $0.date < $1.date }) {
            let summary = CrashSummary(ipsText: crash.text)
            guard throttle.allow(summary.signature, now: now) else { continue }
            reports.append((crash, makeReport(kind: .crash, occurredAt: crash.date, signature: summary.signature,
                                              title: summary.title, message: "LeanMac quit unexpectedly (\(crash.name)).",
                                              context: ["crashedVersion": .string(summary.appVersion ?? "unknown")])))
        }
        saveThrottle()
        guard !reports.isEmpty else { return }
        let services = self.services
        await Task.detached(priority: .utility) {
            let log = Self.buildLog(services.environment)
            for (crash, report) in reports {
                services.queue.enqueue(ReportPayload(report: report, details: services.environment.redactor.redact(crash.text), log: log))
            }
        }.value
        refreshPending()
    }

    /// Records an unexpected error reported through `AppErrors.record`.
    func recordError(signature: String, title: String, message: String, details: String?, now: Date = Date()) async {
        guard services.isEnabled, isAutomaticEnabled else { return }
        guard throttle.allow(signature, now: now) else { return }
        saveThrottle()
        let redactor = services.environment.redactor
        let report = makeReport(kind: .error, occurredAt: now, signature: signature,
                                title: redactor.redact(title), message: redactor.redact(message))
        let services = self.services
        await Task.detached(priority: .utility) {
            services.queue.enqueue(ReportPayload(report: report, details: details.map(redactor.redact),
                                                 log: Self.buildLog(services.environment)))
        }.value
        refreshPending()
        flush()
    }

    // MARK: - User reports

    public enum SubmitResult: Equatable {
        case sent(id: String)
        /// Saved locally; it goes out automatically when the server can be reached.
        case queued
        case failed
    }

    /// Sends a report the user wrote, with the full redacted log and the attached images.
    public func submitUserReport(title: String, description: String, images: [ReportImage]) async -> SubmitResult {
        guard services.isEnabled else { return .failed }
        let report = makeReport(kind: .user, occurredAt: Date(), signature: nil,
                                title: title.isEmpty ? String(description.prefix(80)) : title,
                                message: description)
        let environment = services.environment
        let log = await Task.detached(priority: .userInitiated) { Self.buildLog(environment) }.value
        let payload = ReportPayload(report: report, log: log, images: images)
        guard services.queue.enqueue(payload) != nil else { return .failed }
        refreshPending()
        switch await services.uploader.upload(payload) {
        case .accepted(let id):
            services.queue.remove(report.clientReportId)
            refreshPending()
            return .sent(id: id)
        case .retryLater:
            services.queue.postpone(report.clientReportId, until: Date().addingTimeInterval(300))
            return .queued
        case .rejected:
            services.queue.remove(report.clientReportId)
            refreshPending()
            return .failed
        }
    }

    /// The redacted log exactly as it would be attached, for the user to read before sending.
    public func previewLog() async -> String {
        let environment = services.environment
        return await Task.detached(priority: .userInitiated) {
            Self.readLog(files: environment.logFiles, redactor: environment.redactor)
        }.value
    }

    // MARK: - Sending

    /// Sends every report that is due. Failed sends wait longer each time; rejected ones are dropped.
    public func flush(now: Date = Date()) {
        guard services.isEnabled, !isFlushing else { return }
        if !isAutomaticEnabled { purgeAutomaticReports() }
        let due = services.queue.due(now: now)
        guard !due.isEmpty else { refreshPending(); return }
        isFlushing = true
        let services = self.services
        Task { @MainActor in
            defer { self.isFlushing = false; self.refreshPending() }
            for item in due {
                switch await services.uploader.upload(item.payload) {
                case .accepted:
                    services.queue.remove(item.id)
                case .rejected(let status):
                    appLog("Report \(item.id) rejected by the server (\(status)); dropped")
                    services.queue.remove(item.id)
                case .retryLater(let after):
                    services.queue.postpone(item.id, until: Date().addingTimeInterval(after ?? Self.backoff(attempt: item.attempts)))
                    return          // the server or the network is unavailable: try the rest later too
                }
            }
        }
    }

    static func backoff(attempt: Int) -> TimeInterval {
        min(12 * 3600, 300 * pow(2, Double(min(attempt, 10))))
    }

    // MARK: - Helpers

    private func makeReport(kind: ReportKind, occurredAt: Date, signature: String?, title: String, message: String,
                            context extra: [String: ReportScalar] = [:]) -> ErrorReport {
        let env = services.environment
        var context: [String: ReportScalar] = [
            "uptimeSeconds": .int(Int(ProcessInfo.processInfo.systemUptime)),
            "automaticReports": .bool(isAutomaticEnabled),
        ]
        context.merge(extra) { _, new in new }
        return ErrorReport(installId: installId, kind: kind, occurredAt: occurredAt,
                           app: .init(version: env.appVersion, build: env.appBuild),
                           system: .init(os: env.osVersion, model: env.model, arch: env.arch, locale: env.locale),
                           context: context, signature: signature, title: title, message: message)
    }

    /// The full redacted log, gzipped and cut from the oldest end until it fits the server limit.
    nonisolated static func buildLog(_ env: ReportEnvironment) -> Data? {
        let text = readLog(files: env.logFiles, redactor: env.redactor)
        guard !text.isEmpty else { return nil }
        var data = Data(text.utf8)
        while true {
            guard let gz = Gzip.compress(data) else { return nil }
            if gz.count <= ReportConfig.maxLogBytes { return gz }
            data = data.suffix(data.count / 2)            // keep the most recent half
        }
    }

    private func purgeAutomaticReports() {
        for item in services.queue.items() where item.payload.report.kind != .user {
            services.queue.remove(item.id)
        }
        refreshPending()
    }

    nonisolated static func readLog(files: [URL], redactor: LogRedactor) -> String {
        let text = files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
        return redactor.redact(text)
    }

    private func refreshPending() {
        let count = services.queue.count
        if pendingCount != count { pendingCount = count }
    }

    private func saveThrottle() {
        if let data = try? JSONEncoder().encode(throttle) { defaults.set(data, forKey: Self.throttleKey) }
    }

    /// Existing users get this feature through an automatic update, so tell them once that it is on and where to turn it off.
    private func showNoticeOnce() {
        guard isAutomaticEnabled, !defaults.bool(forKey: Self.noticeKey) else { return }
        defaults.set(true, forKey: Self.noticeKey)
        Notifier.send("reporting-enabled", title: tr("LeanMac now reports crashes"),
                      body: tr("Crash and error reports, with personal details removed, help fix problems. Turn this off in Settings → Diagnostics."),
                      sound: false)
    }
}

/// Bridges `AppErrors.record`, which may run on any thread, to the main-actor reporter.
struct MainActorErrorRecorder: ErrorRecording {
    func record(signature: String, title: String, message: String, details: String?) {
        Task { @MainActor in
            await ErrorReporter.shared.recordError(signature: signature, title: title, message: message, details: details)
        }
    }
}
