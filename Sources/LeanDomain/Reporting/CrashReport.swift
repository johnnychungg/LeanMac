// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit

/// A crash report macOS wrote for LeanMac (`~/Library/Logs/DiagnosticReports/LeanMac-*.ips`), or one MetricKit delivered.
public struct CrashFile: Equatable, Sendable {
    public let name: String
    public let date: Date
    public let text: String

    public init(name: String, date: Date, text: String) {
        self.name = name; self.date = date; self.text = text
    }
}

/// Reads the parts of an `.ips` crash report needed for a title and a stable signature.
/// The format is one JSON header line followed by a JSON body; anything unreadable degrades to a generic summary.
public struct CrashSummary: Equatable, Sendable {
    public let exceptionType: String
    public let signal: String
    public let appVersion: String?
    public let frames: [String]
    public let signature: String

    public init(ipsText: String) {
        // MetricKit: one JSON object with diagnosticMetaData and a callStackTree.
        if let object = Self.json(ipsText), let meta = object["diagnosticMetaData"] as? [String: Any] {
            exceptionType = (meta["exceptionType"]).map { "EXC_\($0)" } ?? "unknown"
            signal = (meta["signal"]).map { "SIG \($0)" } ?? ""
            appVersion = meta["appVersion"] as? String
            var frames: [String] = []
            let stacks = (object["callStackTree"] as? [String: Any])?["callStacks"] as? [[String: Any]] ?? []
            let stack = stacks.first { ($0["threadAttributed"] as? Bool) == true } ?? stacks.first
            var frame = (stack?["callStackRootFrames"] as? [[String: Any]])?.first
            while let current = frame, frames.count < 6 {
                frames.append("\(current["binaryName"] as? String ?? "?") +\(current["offsetIntoBinaryTextSegment"] as? Int ?? 0)")
                frame = (current["subFrames"] as? [[String: Any]])?.first
            }
            self.frames = frames
            signature = Self.signature(exceptionType, signal, frames)
            return
        }

        let parts = ipsText.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
        let header = parts.first.flatMap { Self.json(String($0)) }
        let body = parts.count > 1 ? Self.json(String(parts[1])) : nil

        let exception = body?["exception"] as? [String: Any]
        exceptionType = exception?["type"] as? String ?? "unknown"
        signal = exception?["signal"] as? String ?? ""
        appVersion = header?["app_version"] as? String

        var frames: [String] = []
        if let body, let threads = body["threads"] as? [[String: Any]] {
            let faulting = body["faultingThread"] as? Int
                ?? threads.firstIndex { ($0["triggered"] as? Bool) == true } ?? 0
            let images = (body["usedImages"] as? [[String: Any]])?.map { $0["name"] as? String ?? "?" } ?? []
            if threads.indices.contains(faulting), let list = threads[faulting]["frames"] as? [[String: Any]] {
                for frame in list.prefix(6) {
                    let imageIndex = frame["imageIndex"] as? Int ?? -1
                    let image = images.indices.contains(imageIndex) ? images[imageIndex] : "?"
                    if let symbol = frame["symbol"] as? String {
                        frames.append("\(image) \(symbol)")
                    } else {
                        frames.append("\(image) +\(frame["imageOffset"] as? Int ?? 0)")
                    }
                }
            }
        }
        self.frames = frames
        signature = Self.signature(exceptionType, signal, frames)
    }

    private static func signature(_ type: String, _ signal: String, _ frames: [String]) -> String {
        let key = ([type, signal] + frames).joined(separator: "|")
        let digest = SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "crash:\(type):\(digest)"
    }

    public var title: String {
        let place = frames.first { $0.hasPrefix("LeanMac ") } ?? frames.first
        let what = signal.isEmpty ? exceptionType : "\(exceptionType) (\(signal))"
        return place.map { "Crash: \(what) in \($0)" } ?? "Crash: \(what)"
    }

    private static func json(_ line: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }
}
