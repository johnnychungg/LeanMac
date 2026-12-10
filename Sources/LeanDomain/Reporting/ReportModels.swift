// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Fixed facts about where error reports go. Changing any of them is a privacy decision (see ADR 0006).
public enum ReportConfig {
    public static let endpoint = URL(string: "https://leanmac-report.johnnychung.vip/v1/reports")!
    /// The only host a report may be sent to. Redirects are refused outright.
    public static let allowedHosts: Set<String> = ["leanmac-report.johnnychung.vip"]
    public static let schema = 1
    public static let maxTitle = 200
    public static let maxMessage = 20_000
    /// The crash or error details travel as their own text part.
    public static let maxDetailsBytes = 1024 * 1024
    public static let maxSignature = 200
    public static let maxContextKeys = 40
    /// Compressed log limit agreed with the server.
    public static let maxLogBytes = 4 * 1024 * 1024
    public static let maxImages = 5
    public static let maxImageBytes = 4 * 1024 * 1024
    /// Attached images are scaled down to fit this many pixels on their longer side.
    public static let maxImagePixels = 2560
    /// Reports older than this are dropped from the local queue instead of being sent.
    public static let queueMaxAge: TimeInterval = 7 * 24 * 3600
    public static let queueMaxItems = 50
    public static let maxAttempts = 8
}

public enum ReportKind: String, Codable, Sendable, CaseIterable {
    case crash, error, user
}

/// A scalar context value. The server accepts strings, numbers and booleans only.
public enum ReportScalar: Codable, Equatable, Sendable {
    case string(String), int(Int), double(Double), bool(Bool)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else { self = .string(try c.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        }
    }
}

/// The JSON part of a report, exactly as the server contract defines it.
public struct ErrorReport: Codable, Equatable, Sendable {
    public struct App: Codable, Equatable, Sendable {
        public var version: String
        public var build: Int
        public init(version: String, build: Int) { self.version = version; self.build = build }
    }
    public struct System: Codable, Equatable, Sendable {
        public var os: String
        public var model: String
        public var arch: String
        public var locale: String
        public init(os: String, model: String, arch: String, locale: String) {
            self.os = os; self.model = model; self.arch = arch; self.locale = locale
        }
    }

    public var schema: Int
    public var clientReportId: String
    public var installId: String
    public var kind: ReportKind
    public var occurredAt: String
    public var app: App
    public var system: System
    public var context: [String: ReportScalar]
    public var signature: String?
    public var title: String
    public var message: String

    public init(clientReportId: String = UUID().uuidString.lowercased(), installId: String, kind: ReportKind,
                occurredAt: Date, app: App, system: System, context: [String: ReportScalar] = [:],
                signature: String?, title: String, message: String) {
        self.schema = ReportConfig.schema
        self.clientReportId = clientReportId
        self.installId = installId
        self.kind = kind
        self.occurredAt = ErrorReport.iso(occurredAt)
        self.app = app
        self.system = system
        self.context = context
        self.signature = signature
        self.title = title
        self.message = message
        normalize()
    }

    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    /// Enforces the server's limits locally so a report is never rejected for its size.
    public mutating func normalize() {
        title = Self.clean(title, max: ReportConfig.maxTitle)
        if title.isEmpty { title = kind.rawValue }
        message = Self.clean(message, max: ReportConfig.maxMessage)
        signature = signature.map { Self.clean($0, max: ReportConfig.maxSignature) }
        if context.count > ReportConfig.maxContextKeys {
            context = Dictionary(uniqueKeysWithValues: context.sorted { $0.key < $1.key }.prefix(ReportConfig.maxContextKeys).map { ($0.key, $0.value) })
        }
    }

    /// Drops control characters other than newline and tab, then cuts to `max` characters.
    public static func clean(_ text: String, max: Int) -> String {
        let scalars = text.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0) }
        let cleaned = String(String.UnicodeScalarView(scalars))
        return cleaned.count > max ? String(cleaned.prefix(max)) : cleaned
    }
}

/// An image the user attached to a report.
public struct ReportImage: Equatable, Sendable {
    public enum Format: String, Sendable { case png, jpeg }
    public let data: Data
    public let format: Format

    /// Accepts only real PNG or JPEG data (checked by magic bytes) within the size limit.
    public init?(data: Data) {
        guard data.count > 8, data.count <= ReportConfig.maxImageBytes else { return nil }
        let head = [UInt8](data.prefix(8))
        if head == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { format = .png }
        else if head[0] == 0xFF, head[1] == 0xD8, head[2] == 0xFF { format = .jpeg }
        else { return nil }
        self.data = data
    }

    public var mimeType: String { format == .png ? "image/png" : "image/jpeg" }
}

/// What the server said about one upload.
public enum ReportUploadResult: Equatable, Sendable {
    /// Stored (or already stored under the same client id).
    case accepted(id: String)
    /// Try again later.
    case retryLater(after: TimeInterval?)
    /// The server will never accept this report; drop it.
    case rejected(status: Int)
}
