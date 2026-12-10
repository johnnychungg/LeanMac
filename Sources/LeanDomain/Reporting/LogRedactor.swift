// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Removes personal data from log and crash text before it leaves the Mac.
/// Technical content (messages, error codes, versions, timestamps) is kept so a report can still be debugged.
public struct LogRedactor: Sendable {
    /// The user's home folder, e.g. `/Users/jane`.
    public var homeDirectory: String
    /// Names that identify the person or the Mac: the short user name, the full name, the computer name, serials.
    public var identifiers: [String]

    public init(homeDirectory: String, identifiers: [String]) {
        self.homeDirectory = homeDirectory
        // Longest first so "Jane Doe" is replaced before "Jane"; very short names would hit ordinary words.
        self.identifiers = Array(Set(identifiers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 3 })).sorted { $0.count > $1.count }
    }

    private static let patterns: [(NSRegularExpression, String)] = {
        let list: [(String, String)] = [
            (#"/Users/[^/\s"']+"#, "/Users/<user>"),
            (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "<email>"),
            (#"\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b"#, "<mac-address>"),
            (#"\b(?!127\.0\.0\.1\b)(?:\d{1,3}\.){3}\d{1,3}\b"#, "<ip>"),
        ]
        return list.compactMap { pattern, replacement in
            (try? NSRegularExpression(pattern: pattern)).map { ($0, replacement) }
        }
    }()

    public func redact(_ text: String) -> String {
        var out = text
        if homeDirectory.count > 1 {
            out = out.replacingOccurrences(of: homeDirectory, with: "~")
        }
        for (regex, replacement) in Self.patterns {
            let range = NSRange(out.startIndex..., in: out)
            out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: replacement)
        }
        // Whole words only: a user called "Lee" must not turn "Sleep Guard" into "S<redacted>p Guard".
        for name in identifiers {
            let pattern = "(?<![\\p{L}\\p{N}_])" + NSRegularExpression.escapedPattern(for: name) + "(?![\\p{L}\\p{N}_])"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "<redacted>")
        }
        return out
    }
}
