#!/usr/bin/env swift
// SPDX-License-Identifier: GPL-3.0-only
//
// Checks App/Bundle/Localization against the tr("…") calls in the Swift sources.
//
//   Errors   (exit 1): a translation key that no code uses, a placeholder mismatch, a malformed line.
//   Warnings:          an English string that a language has not translated yet (error with --strict).
//
// Usage: Scripts/check-l10n.swift [--strict]

import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    .deletingLastPathComponent().deletingLastPathComponent()
let strict = CommandLine.arguments.dropFirst().contains("--strict")

struct ParseError: Error, CustomStringConvertible {
    let description: String
}

let escapes: [Unicode.Scalar: String] = ["n": "\n", "t": "\t", "\"": "\"", "\\": "\\", "'": "'", "0": "\0", "r": "\r"]

/// `s[i]` is the opening quote. Returns the key format, the placeholder count and the index after the literal.
func parseLiteral(_ s: [Unicode.Scalar], _ i: Int) throws -> (key: String, count: Int, end: Int) {
    var j = i + 1
    var out = ""
    var count = 0
    func at(_ k: Int) throws -> Unicode.Scalar {
        guard k < s.count else { throw ParseError(description: "unterminated string literal") }
        return s[k]
    }
    while j < s.count {
        let c = s[j]
        if c == "\\" {
            let n = try at(j + 1)
            if n == "(" {
                var depth = 1
                var k = j + 2
                while depth > 0 {
                    let ch = try at(k)
                    if ch == "\"" {
                        k = try parseLiteral(s, k).end
                        continue
                    }
                    if ch == "(" { depth += 1 }
                    if ch == ")" { depth -= 1 }
                    k += 1
                }
                out += "%@"
                count += 1
                j = k
                continue
            }
            if n == "u" {
                guard try at(j + 2) == "{" else { throw ParseError(description: "malformed \\u escape") }
                var k = j + 3
                var hex = ""
                while k < s.count, s[k].properties.isASCIIHexDigit {
                    hex.unicodeScalars.append(s[k])
                    k += 1
                }
                guard try at(k) == "}", let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) else {
                    throw ParseError(description: "malformed \\u escape")
                }
                out += String(scalar).replacingOccurrences(of: "%", with: "%%")
                j = k + 1
                continue
            }
            guard let escaped = escapes[n] else { throw ParseError(description: "unknown escape \\\(n)") }
            out += escaped.replacingOccurrences(of: "%", with: "%%")
            j += 2
            continue
        }
        if c == "\"" {
            return (out, count, j + 1)
        }
        if c == "%" { out += "%%" } else { out.unicodeScalars.append(c) }
        j += 1
    }
    throw ParseError(description: "unterminated string literal")
}

func isIdentifierOrDot(_ c: Unicode.Scalar) -> Bool {
    c.isASCII && (c.properties.isAlphabetic || ("0"..."9").contains(c) || c == "_" || c == ".")
}

func isSpace(_ c: Unicode.Scalar) -> Bool { c.properties.isWhitespace }

func swiftFiles(under directory: String) -> [URL] {
    let base = root.appendingPathComponent(directory)
    guard let enumerator = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { return [] }
    return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
}

func codeKeys() -> [String: Int] {
    var keys: [String: Int] = [:]
    let funcPrefix = Array("func ".unicodeScalars)
    for url in swiftFiles(under: "Sources") + swiftFiles(under: "App") {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            print("ERROR cannot read \(url.path)")
            exit(1)
        }
        let s = Array(text.unicodeScalars)
        var i = 0
        while i + 2 < s.count {
            defer { i += 1 }
            guard s[i] == "t", s[i + 1] == "r", s[i + 2] == "(" else { continue }
            if i > 0, isIdentifierOrDot(s[i - 1]) { continue }
            var q = i + 3
            while q < s.count, isSpace(s[q]) { q += 1 }
            guard q < s.count, s[q] == "\"" else { continue }
            if i >= 5, Array(s[(i - 5)..<i]) == funcPrefix { continue }
            do {
                let parsed = try parseLiteral(s, q)
                keys[parsed.key] = parsed.count
            } catch {
                print("ERROR cannot parse tr() in \(url.path): \(error)")
                exit(1)
            }
        }
    }
    return keys
}

func regex(_ pattern: String) -> NSRegularExpression {
    try! NSRegularExpression(pattern: pattern)
}

let linePattern = regex(#"^"((?:\\.|[^"\\])*)"\s*=\s*"((?:\\.|[^"\\])*)";\s*$"#)
let escapePattern = regex(#"\\(.)"#)
let placeholderPattern = regex(#"%(?:(\d+)\$)?(%|@)"#)

func group(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
    guard let range = Range(match.range(at: index), in: text) else { return nil }
    return String(text[range])
}

func unescape(_ s: String) -> String {
    var result = ""
    var last = s.startIndex
    for match in escapePattern.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
        let range = Range(match.range, in: s)!
        result += s[last..<range.lowerBound]
        let escaped = group(match, 1, in: s)!
        result += ["n": "\n", "t": "\t"][escaped] ?? escaped
        last = range.upperBound
    }
    return result + s[last...]
}

/// Returns how many plain `%@` a value uses and which positional `%N$@` indexes it uses.
func placeholders(_ value: String) -> (plain: Int, positional: Set<Int>) {
    var plain = 0
    var positional = Set<Int>()
    for match in placeholderPattern.matches(in: value, range: NSRange(value.startIndex..., in: value)) {
        if group(match, 2, in: value) == "%" { continue }
        if let index = group(match, 1, in: value) {
            positional.insert(Int(index)!)
        } else {
            plain += 1
        }
    }
    return (plain, positional)
}

func clip(_ s: String, _ length: Int) -> String {
    var out = ""
    out.unicodeScalars.append(contentsOf: s.unicodeScalars.prefix(length))
    return out
}

func scalarOrder(_ a: String, _ b: String) -> Bool {
    a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars)
}

var errors: [String] = []
var warnings: [String] = []
let keys = codeKeys()
let localization = root.appendingPathComponent("App/Bundle/Localization")
let files = ((try? FileManager.default.contentsOfDirectory(atPath: localization.path)) ?? [])
    .filter { !$0.hasPrefix(".") && $0.hasSuffix(".lproj") }
    .map { localization.appendingPathComponent($0).appendingPathComponent("Localizable.strings").path }
    .filter { FileManager.default.fileExists(atPath: $0) }
    .sorted(by: scalarOrder)
if files.isEmpty {
    errors.append("no Localizable.strings found")
}
for path in files {
    let lang = URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
    guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
        errors.append("\(lang): cannot read \(path)")
        continue
    }
    var seen: [String: String] = [:]
    var lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    if lines.last == "" { lines.removeLast() }
    for (offset, raw) in lines.enumerated() {
        let n = offset + 1
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") || trimmed.hasPrefix("//")
            || trimmed.hasSuffix("*/") {
            continue
        }
        guard let match = linePattern.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) else {
            errors.append("\(lang):\(n) malformed line: \(clip(raw, 70))")
            continue
        }
        let key = unescape(group(match, 1, in: raw) ?? "")
        let value = unescape(group(match, 2, in: raw) ?? "")
        if seen[key] != nil {
            errors.append("\(lang):\(n) duplicate key: \(clip(key, 70))")
        }
        seen[key] = value
        guard let expected = keys[key] else {
            errors.append("\(lang):\(n) unused key (no tr() uses it): \(clip(key, 70))")
            continue
        }
        let (plain, positional) = placeholders(value)
        if !positional.isEmpty {
            if plain > 0 {
                errors.append("\(lang):\(n) mixes %@ and %N$@: \(clip(key, 70))")
            } else if positional != Set(expected > 0 ? Array(1...expected) : []) {
                let list = positional.sorted().map(String.init).joined(separator: ", ")
                errors.append("\(lang):\(n) placeholders [\(list)] but the code passes \(expected) value(s): \(clip(key, 70))")
            }
        } else if plain != expected {
            errors.append("\(lang):\(n) has \(plain) placeholder(s) but the code passes \(expected): \(clip(key, 70))")
        }
    }
    for key in keys.keys.filter({ seen[$0] == nil }).sorted(by: scalarOrder) {
        warnings.append("\(lang): not translated yet: \(clip(key, 80))")
    }
}
for warning in warnings.prefix(40) {
    print("WARNING", warning)
}
if warnings.count > 40 {
    print("WARNING ... and \(warnings.count - 40) more untranslated strings")
}
for error in errors {
    print("ERROR", error)
}
print("\(keys.count) keys in code, \(files.count) language file(s), \(errors.count) error(s), \(warnings.count) untranslated")
exit(errors.isEmpty && !(strict && !warnings.isEmpty) ? 0 : 1)
