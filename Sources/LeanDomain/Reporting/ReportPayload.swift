// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Everything one upload carries: the JSON report plus the optional gzipped log and images.
public struct ReportPayload: Equatable, Sendable {
    public var report: ErrorReport
    /// Crash report or error details (redacted), sent as a text part.
    public var details: String?
    /// Redacted log text, gzipped.
    public var log: Data?
    public var images: [ReportImage]

    public init(report: ErrorReport, details: String? = nil, log: Data? = nil, images: [ReportImage] = []) {
        self.report = report
        self.details = details.map(Self.limitDetails)
        self.log = log.flatMap { $0.count <= ReportConfig.maxLogBytes ? $0 : nil }
        self.images = Array(images.prefix(ReportConfig.maxImages))
    }

    /// Builds the `multipart/form-data` body. Returns the body and the Content-Type header value.
    public func multipartBody(boundary: String = "LeanMac-" + UUID().uuidString) throws -> (body: Data, contentType: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var body = Data()
        func part(_ name: String, filename: String?, type: String, data: Data) {
            body.append(Data("--\(boundary)\r\n".utf8))
            var disposition = "Content-Disposition: form-data; name=\"\(name)\""
            if let filename { disposition += "; filename=\"\(filename)\"" }
            body.append(Data("\(disposition)\r\nContent-Type: \(type)\r\n\r\n".utf8))
            body.append(data)
            body.append(Data("\r\n".utf8))
        }
        part("report", filename: nil, type: "application/json", data: try encoder.encode(report))
        if let details, !details.isEmpty {
            part("details", filename: "details.txt", type: "text/plain; charset=utf-8", data: Data(details.utf8))
        }
        if let log { part("log", filename: "leanmac.log.gz", type: "application/gzip", data: log) }
        for (index, image) in images.enumerated() {
            part("image\(index)", filename: "image\(index).\(image.format == .png ? "png" : "jpg")", type: image.mimeType, data: image.data)
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return (body, "multipart/form-data; boundary=\(boundary)")
    }

    /// Cleans the text and keeps it within the byte limit, cutting on a character boundary.
    static func limitDetails(_ text: String) -> String {
        let cleaned = ErrorReport.clean(text, max: Int.max)
        guard cleaned.utf8.count > ReportConfig.maxDetailsBytes else { return cleaned }
        var bytes = 0
        var end = cleaned.startIndex
        for index in cleaned.indices {
            let size = cleaned[index].utf8.count
            if bytes + size > ReportConfig.maxDetailsBytes { break }
            bytes += size
            end = cleaned.index(after: index)
        }
        return String(cleaned[..<end])
    }
}
