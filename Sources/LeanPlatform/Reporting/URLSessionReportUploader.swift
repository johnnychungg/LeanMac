// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import LeanDomain

/// Posts reports to `ReportConfig.endpoint`. HTTPS only, the allowlisted host only, redirects refused,
/// no cookies or cache, and a generic User-Agent.
public final class URLSessionReportUploader: NSObject, ReportUploading, URLSessionTaskDelegate, @unchecked Sendable {
    private let endpoint: URL
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.httpAdditionalHeaders = ["User-Agent": "LeanMac-report"]
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    public init(endpoint: URL = ReportConfig.endpoint) {
        self.endpoint = endpoint
        super.init()
    }

    public static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(), ReportConfig.allowedHosts.contains(host) else { return false }
        return true
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    public func upload(_ payload: ReportPayload) async -> ReportUploadResult {
        guard Self.isAllowed(endpoint) else { return .rejected(status: 0) }
        let built: (body: Data, contentType: String)
        do { built = try payload.multipartBody() } catch { return .rejected(status: 0) }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue(built.contentType, forHTTPHeaderField: "Content-Type")
        do {
            let (data, response) = try await session.upload(for: request, from: built.body)
            guard let http = response as? HTTPURLResponse else { return .retryLater(after: nil) }
            return Self.interpret(status: http.statusCode, body: data,
                                  retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        } catch {
            return .retryLater(after: nil)
        }
    }

    static func interpret(status: Int, body: Data, retryAfter: String?) -> ReportUploadResult {
        switch status {
        case 200, 202:
            let id = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["id"] as? String ?? ""
            return .accepted(id: id)
        case 429:
            return .retryLater(after: retryAfter.flatMap(TimeInterval.init))
        case 400, 413, 415:
            return .rejected(status: status)
        default:
            return .retryLater(after: nil)
        }
    }
}
