#!/usr/bin/env swift
// SPDX-License-Identifier: GPL-3.0-only
//
// Verify a signed release manifest and the ZIP or DMG it points to.
//
// Usage: Scripts/update-metadata.swift verify MANIFEST SIGNATURE ARCHIVE
//
// macOS only. Ed25519 verification calls OpenSSL 3 or later (Homebrew), because the system LibreSSL lacks -rawin.

import CryptoKit
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    .deletingLastPathComponent().deletingLastPathComponent()
let repo = "johnnychungg/LeanMac"

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// MARK: - Helpers

func fullMatch(_ pattern: String, _ value: Any?) -> Bool {
    guard let text = value as? String else { return false }
    return text.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
}

func fileSize(_ url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes[.size] as? NSNumber)?.intValue ?? 0
}

/// Runs a tool by absolute path or from PATH; its output goes to the terminal.
func run(_ arguments: [String]) throws {
    let process = Process()
    if arguments[0].hasPrefix("/") {
        process.executableURL = URL(fileURLWithPath: arguments[0])
        process.arguments = Array(arguments.dropFirst())
    } else {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
    }
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw Failure("Command \(arguments) returned non-zero exit status \(process.terminationStatus).")
    }
}

func base64Strict(_ text: String) throws -> Data {
    guard let data = Data(base64Encoded: text) else { throw Failure("Invalid base64 data") }
    return data
}

func sha256Hex(_ url: URL) throws -> String {
    let digest = SHA256.hash(data: try Data(contentsOf: url))
    return digest.map { String(format: "%02x", $0) }.joined()
}

/// True only for a JSON integer (not a boolean or a number with a fraction or exponent).
func isJSONInteger(_ value: Any?) -> Bool {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
    return !CFNumberIsFloatType(number)
}

func trimmedASCIIWhitespace(_ data: Data) -> Data {
    let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D]
    guard let first = data.firstIndex(where: { !whitespace.contains($0) }),
          let last = data.lastIndex(where: { !whitespace.contains($0) }) else { return Data() }
    return data[first...last]
}

// MARK: - Checks

func validate(manifest: URL, signature: URL, work: URL) throws -> (payload: Data, signature: String, manifest: [String: Any]) {
    if try fileSize(manifest) > 64 * 1024 { throw Failure("Manifest exceeds the app's size limit") }
    if try fileSize(signature) > 1024 { throw Failure("Signature exceeds the app's size limit") }
    let payload = try Data(contentsOf: manifest)
    guard let encodedSignature = String(data: trimmedASCIIWhitespace(try Data(contentsOf: signature)), encoding: .ascii) else {
        throw Failure("Invalid base64 data")
    }
    let config = try String(contentsOf: root.appendingPathComponent("Sources/LeanDomain/Update/UpdateManifest.swift"),
                            encoding: .utf8)
    guard let match = config.range(of: #"publicKeyBase64 = "[A-Za-z0-9+/=]+""#, options: .regularExpression) else {
        throw Failure("The app has no pinned public key")
    }
    let key = config[match].dropFirst(#"publicKeyBase64 = ""#.count).dropLast()
    let publicKey = work.appendingPathComponent("public.der")
    // DER prefix of an Ed25519 SubjectPublicKeyInfo, followed by the 32-byte raw key.
    let derPrefix: [UInt8] = [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00]
    try (Data(derPrefix) + base64Strict(String(key))).write(to: publicKey)
    let rawSignature = work.appendingPathComponent("signature.bin")
    try base64Strict(encodedSignature).write(to: rawSignature)
    let openssl = ["/opt/homebrew/bin/openssl", "/usr/local/bin/openssl"]
        .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "openssl"
    try run([openssl, "pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER",
             "-inkey", publicKey.path, "-sigfile", rawSignature.path, "-in", manifest.path])

    guard let result = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
        throw Failure("Manifest is not a JSON object")
    }
    guard let version = result["version"] as? String, fullMatch("[0-9]+\\.[0-9]+\\.[0-9]+", version) else {
        throw Failure("Expected a stable release version")
    }
    let urls = ["zip", "dmg"].map { "https://github.com/\(repo)/releases/download/v\(version)/LeanMac-\(version).\($0)" }
    guard let url = result["url"] as? String, urls.contains(url) else {
        throw Failure("Manifest download URL does not match the release")
    }
    guard isJSONInteger(result["build"]), let build = result["build"] as? Int, build >= 1 else {
        throw Failure("Invalid manifest build")
    }
    guard fullMatch("[0-9]+\\.[0-9]+(?:\\.[0-9]+)?", result["minimumSystemVersion"]) else {
        throw Failure("Invalid minimum system version")
    }
    guard result["notesURL"] as? String == "https://github.com/\(repo)/releases/tag/v\(version)" else {
        throw Failure("Manifest notes URL does not match the release")
    }
    guard fullMatch("[a-f0-9]{64}", result["sha256"]) else {
        throw Failure("Invalid manifest checksum")
    }
    return (payload, encodedSignature, result)
}

func verifyArchive(_ archive: URL, manifest: [String: Any]) throws {
    if try fileSize(archive) > 100 * 1024 * 1024 { throw Failure("ZIP exceeds the app's size limit") }
    guard try sha256Hex(archive) == manifest["sha256"] as? String else {
        throw Failure("ZIP does not match the signed manifest")
    }
}

// MARK: - Main

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count == 4, arguments[0] == "verify" else {
    FileHandle.standardError.write(Data("usage: update-metadata.swift verify MANIFEST SIGNATURE ARCHIVE\n".utf8))
    exit(2)
}

let work = FileManager.default.temporaryDirectory.appendingPathComponent("leanmac-update-\(UUID().uuidString)")
var status: Int32 = 0
do {
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    let files = arguments.dropFirst().map { URL(fileURLWithPath: $0) }
    let (_, _, manifest) = try validate(manifest: files[0], signature: files[1], work: work)
    try verifyArchive(files[2], manifest: manifest)
} catch {
    FileHandle.standardError.write(Data("Update metadata: \(error)\n".utf8))
    status = 1
}
try? FileManager.default.removeItem(at: work)
exit(status)
