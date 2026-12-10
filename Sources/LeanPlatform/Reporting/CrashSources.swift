// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import LeanDomain
#if canImport(MetricKit)
import MetricKit
#endif

/// The crash reports macOS writes for LeanMac in `~/Library/Logs/DiagnosticReports` (`LeanMac-<date>.ips`).
public struct DiagnosticReportsCrashSource: CrashReportSource {
    public let directory: URL
    public let processName: String
    public static let maxBytes = 2 * 1024 * 1024

    public init(directory: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/DiagnosticReports"),
                processName: String = "LeanMac") {
        self.directory = directory
        self.processName = processName
    }

    public func crashes(since date: Date) -> [CrashFile] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return files.compactMap { url -> CrashFile? in
            let name = url.lastPathComponent
            guard name.hasPrefix(processName + "-") || name.hasPrefix(processName + "_"),
                  ["ips", "crash"].contains(url.pathExtension),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified > date,
                  (values.fileSize ?? Int.max) <= Self.maxBytes,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return CrashFile(name: name, date: modified, text: text)
        }
        .sorted { $0.date < $1.date }
    }
}

/// Crash diagnostics MetricKit hands to the app on a later launch. They are saved to disk as they arrive and read
/// back like any other crash source. Delivery is not guaranteed for apps outside the App Store, so this is a
/// second source next to `DiagnosticReportsCrashSource`.
public final class MetricKitCrashSource: NSObject, CrashReportSource, @unchecked Sendable {
    public let directory: URL

    public init(directory: URL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/LeanMac/MetricKit", isDirectory: true)) {
        self.directory = directory
        super.init()
    }

    public func start() {
        #if canImport(MetricKit)
        MXMetricManager.shared.add(self)
        #endif
    }

    public func crashes(since date: Date) -> [CrashFile] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.compactMap { url -> CrashFile? in
            guard url.pathExtension == "json",
                  let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified > date, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return CrashFile(name: url.lastPathComponent, date: modified, text: text)
        }
        .sorted { $0.date < $1.date }
    }

    func save(_ json: Data) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent("MetricKit-\(UUID().uuidString).json")
        try? json.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

#if canImport(MetricKit)
extension MetricKitCrashSource: MXMetricManagerSubscriber {
    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] { save(crash.jsonRepresentation()) }
        }
    }
}
#endif
