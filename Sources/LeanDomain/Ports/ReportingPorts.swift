// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Sends one report to `ReportConfig.endpoint` (HTTPS, allowlisted host, no redirects).
public protocol ReportUploading: Sendable {
    func upload(_ payload: ReportPayload) async -> ReportUploadResult
}

/// Finds crash reports macOS (or MetricKit) wrote for LeanMac.
public protocol CrashReportSource: Sendable {
    /// Crash reports newer than `date`, oldest first.
    func crashes(since date: Date) -> [CrashFile]
}

/// Facts about this copy of the app and this Mac that every report carries.
public struct ReportEnvironment: Sendable {
    public var appVersion: String
    public var appBuild: Int
    public var osVersion: String
    public var model: String
    public var arch: String
    public var locale: String
    /// Used only to redact personal data from logs, never sent.
    public var redactor: LogRedactor
    /// The app log files, oldest first (`leanmac.log.1`, then `leanmac.log`).
    public var logFiles: [URL]

    public init(appVersion: String, appBuild: Int, osVersion: String, model: String, arch: String, locale: String,
                redactor: LogRedactor, logFiles: [URL]) {
        self.appVersion = appVersion; self.appBuild = appBuild; self.osVersion = osVersion
        self.model = model; self.arch = arch; self.locale = locale
        self.redactor = redactor; self.logFiles = logFiles
    }
}

public struct ReportingServices: Sendable {
    public var uploader: ReportUploading
    public var crashSources: [CrashReportSource]
    public var queue: ReportQueue
    public var environment: ReportEnvironment
    /// False in contributor builds and before `AppContainer` installs the real services.
    public var isEnabled: Bool

    public init(uploader: ReportUploading, crashSources: [CrashReportSource], queue: ReportQueue,
                environment: ReportEnvironment, isEnabled: Bool) {
        self.uploader = uploader; self.crashSources = crashSources; self.queue = queue
        self.environment = environment; self.isEnabled = isEnabled
    }

    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var services: ReportingServices?
    }
    private static let box = Box()

    /// Installed once at launch by `AppContainer`; before that (previews, tests) reporting is inert.
    public static var current: ReportingServices {
        get { box.lock.lock(); defer { box.lock.unlock() }; return box.services ?? .inert }
        set { box.lock.lock(); defer { box.lock.unlock() }; box.services = newValue }
    }

    public static var inert: ReportingServices {
        ReportingServices(
            uploader: InertReportUploader(), crashSources: [],
            queue: ReportQueue(directory: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("LeanMac-inert-reports")),
            environment: ReportEnvironment(appVersion: "0.0.0", appBuild: 0, osVersion: "", model: "", arch: "", locale: "",
                                           redactor: LogRedactor(homeDirectory: NSHomeDirectory(), identifiers: []), logFiles: []),
            isEnabled: false)
    }
}

struct InertReportUploader: ReportUploading {
    func upload(_ payload: ReportPayload) async -> ReportUploadResult { .retryLater(after: nil) }
}

/// Receives errors that are worth an automatic report. Installed by the reporting feature.
public protocol ErrorRecording: Sendable {
    func record(signature: String, title: String, message: String, details: String?)
}

/// Injection point for automatic error reports (same pattern as `Notifier`). The default does nothing.
public enum AppErrors {
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var recorder: ErrorRecording?
    }
    private static let box = Box()

    public static var recorder: ErrorRecording? {
        get { box.lock.lock(); defer { box.lock.unlock() }; return box.recorder }
        set { box.lock.lock(); defer { box.lock.unlock() }; box.recorder = newValue }
    }

    /// Records an unexpected failure. `signature` groups repeats (e.g. "helper.charge-command"); it must not contain
    /// personal data. The message is redacted before it is stored or sent. Safe from any thread.
    public static func record(_ signature: String, _ title: String, message: String, details: String? = nil) {
        appLog("Error report: \(signature): \(message)")
        recorder?.record(signature: signature, title: title, message: message, details: details)
    }
}
