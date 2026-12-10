// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A report waiting to be sent, stored as one folder so a crash or a lost connection never loses it.
public struct QueuedReport: Equatable, Sendable {
    public let id: String
    public var payload: ReportPayload
    public var attempts: Int
    public var notBefore: Date
    public let createdAt: Date
}

/// File-backed outbox under Application Support. Folder 0700, files 0600; one folder per report:
/// `meta.json`, `report.json`, optional `log.gz` and `image<n>`.
public final class ReportQueue: @unchecked Sendable {
    private struct Meta: Codable {
        var attempts: Int
        var notBefore: Date
        var createdAt: Date
        var imageFormats: [String]
    }

    public let directory: URL
    private let lock = NSLock()
    private let fm = FileManager.default

    public init(directory: URL) {
        self.directory = directory
    }

    public static var defaultDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/LeanMac/Reports", isDirectory: true)
    }

    @discardableResult
    public func enqueue(_ payload: ReportPayload, now: Date = Date()) -> String? {
        lock.lock(); defer { lock.unlock() }
        prepareDirectory()
        let id = payload.report.clientReportId
        let folder = directory.appendingPathComponent(id, isDirectory: true)
        guard !fm.fileExists(atPath: folder.path) else { return id }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try write(JSONEncoder().encode(payload.report), to: folder.appendingPathComponent("report.json"))
            if let details = payload.details { try write(Data(details.utf8), to: folder.appendingPathComponent("details.txt")) }
            if let log = payload.log { try write(log, to: folder.appendingPathComponent("log.gz")) }
            for (index, image) in payload.images.enumerated() {
                try write(image.data, to: folder.appendingPathComponent("image\(index)"))
            }
            let meta = Meta(attempts: 0, notBefore: now, createdAt: now, imageFormats: payload.images.map(\.format.rawValue))
            try write(JSONEncoder().encode(meta), to: folder.appendingPathComponent("meta.json"))
        } catch {
            try? fm.removeItem(at: folder)
            return nil
        }
        trimLocked()
        return id
    }

    /// Reports that may be sent now, oldest first. Expired or unreadable entries are removed.
    public func due(now: Date = Date()) -> [QueuedReport] {
        lock.lock(); defer { lock.unlock() }
        return allLocked().filter { $0.notBefore <= now }
            .filter { item in
                if now.timeIntervalSince(item.createdAt) > ReportConfig.queueMaxAge || item.attempts >= ReportConfig.maxAttempts {
                    removeLocked(item.id); return false
                }
                return true
            }
    }

    /// Every queued report, oldest first, without expiring anything.
    public func items() -> [QueuedReport] {
        lock.lock(); defer { lock.unlock() }
        return allLocked()
    }

    public var count: Int {
        lock.lock(); defer { lock.unlock() }
        return folders().count
    }

    public func remove(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        removeLocked(id)
    }

    /// Records a failed attempt and when to try again.
    public func postpone(_ id: String, until date: Date) {
        lock.lock(); defer { lock.unlock() }
        let url = directory.appendingPathComponent(id).appendingPathComponent("meta.json")
        guard let data = try? Data(contentsOf: url), var meta = try? JSONDecoder().decode(Meta.self, from: data) else { return }
        meta.attempts += 1
        meta.notBefore = date
        if let encoded = try? JSONEncoder().encode(meta) { try? write(encoded, to: url) }
    }

    // MARK: - Private

    private func prepareDirectory() {
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func folders() -> [URL] {
        ((try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.hasDirectoryPath || (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private func allLocked() -> [QueuedReport] {
        folders().compactMap { folder -> QueuedReport? in
            let id = folder.lastPathComponent
            guard let metaData = try? Data(contentsOf: folder.appendingPathComponent("meta.json")),
                  let meta = try? JSONDecoder().decode(Meta.self, from: metaData),
                  let reportData = try? Data(contentsOf: folder.appendingPathComponent("report.json")),
                  let report = try? JSONDecoder().decode(ErrorReport.self, from: reportData) else {
                try? fm.removeItem(at: folder)
                return nil
            }
            let log = try? Data(contentsOf: folder.appendingPathComponent("log.gz"))
            let details = try? String(contentsOf: folder.appendingPathComponent("details.txt"), encoding: .utf8)
            let images = meta.imageFormats.indices.compactMap { index in
                (try? Data(contentsOf: folder.appendingPathComponent("image\(index)"))).flatMap(ReportImage.init(data:))
            }
            return QueuedReport(id: id, payload: ReportPayload(report: report, details: details, log: log, images: images),
                                attempts: meta.attempts, notBefore: meta.notBefore, createdAt: meta.createdAt)
        }
        .sorted { $0.createdAt < $1.createdAt }
    }

    private func removeLocked(_ id: String) {
        guard !id.isEmpty, !id.contains("/"), id != ".", id != ".." else { return }
        try? fm.removeItem(at: directory.appendingPathComponent(id, isDirectory: true))
    }

    /// Keeps the outbox bounded: the oldest reports go first.
    private func trimLocked() {
        let items = allLocked()
        guard items.count > ReportConfig.queueMaxItems else { return }
        for item in items.prefix(items.count - ReportConfig.queueMaxItems) { removeLocked(item.id) }
    }
}
