#!/usr/bin/env swift
// SPDX-License-Identifier: GPL-3.0-only
//
// Add file and line numbers to the LeanMac frames of a macOS .ips crash report.
//
// Usage: Scripts/symbolicate-crash.swift VERSION CRASH.ips [--dsym PATH]
//
// VERSION is the version that crashed (the report's "Source version"). Without --dsym the script
// downloads LeanMac-VERSION.dSYM.zip from the GitHub release with `gh`. PATH may be that zip, a
// .dSYM bundle or the DWARF file inside it. Releases have a dSYM from 1.7.0 on. macOS only (atos, dwarfdump).

import Foundation

let appImage = "LeanMac"

/// Temporary directory removed on every exit path.
var workdirToRemove: String?

func fail(_ message: String) -> Never {
    if let workdirToRemove { try? FileManager.default.removeItem(atPath: workdirToRemove) }
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

struct ToolResult {
    let status: Int32
    let output: String
    let error: String
}

func run(_ arguments: [String]) -> ToolResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    let out = Pipe()
    let err = Pipe()
    process.standardOutput = out
    process.standardError = err
    do { try process.run() } catch { return ToolResult(status: 127, output: "", error: "\(error)") }
    // Read both pipes before waiting so a large output cannot block the tool.
    var errorData = Data()
    let group = DispatchGroup()
    group.enter()
    DispatchQueue.global().async {
        errorData = err.fileHandleForReading.readDataToEndOfFile()
        group.leave()
    }
    let outputData = out.fileHandleForReading.readDataToEndOfFile()
    group.wait()
    process.waitUntilExit()
    return ToolResult(status: process.terminationStatus,
                      output: String(decoding: outputData, as: UTF8.self),
                      error: String(decoding: errorData, as: UTF8.self))
}

func runChecked(_ arguments: [String]) -> String {
    let result = run(arguments)
    if result.status != 0 {
        fail("\(arguments[0]) failed (exit status \(result.status)): \(result.error.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
    return result.output
}

func loadIPS(_ path: String) -> (header: [String: Any], body: [String: Any]) {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { fail("Cannot read \(path).") }
    let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
    let headerText = parts.first.map(String.init) ?? ""
    let bodyText = parts.count > 1 ? String(parts[1]) : ""
    guard let header = try? JSONSerialization.jsonObject(with: Data(headerText.utf8)) as? [String: Any],
          let body = try? JSONSerialization.jsonObject(with: Data(bodyText.utf8)) as? [String: Any] else {
        fail("\(path) is not a .ips crash report (header line followed by a JSON body).")
    }
    return (header, body)
}

func dwarfFile(_ input: String, workdir: String) -> String {
    var path = input
    if path.hasSuffix(".zip") {
        _ = runChecked(["ditto", "-x", "-k", path, workdir])
        let bundles = ((try? FileManager.default.contentsOfDirectory(atPath: workdir)) ?? []).filter { $0.hasSuffix(".dSYM") }
        guard let bundle = bundles.first else { fail("No .dSYM bundle inside \(path).") }
        path = (workdir as NSString).appendingPathComponent(bundle)
    }
    if path.hasSuffix(".dSYM") {
        path = (path as NSString).appendingPathComponent("Contents/Resources/DWARF/\(appImage)")
    }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
        fail("DWARF file not found: \(path)")
    }
    return path
}

func downloadDSYM(version: String, workdir: String) -> String {
    let name = "LeanMac-\(version).dSYM.zip"
    let result = run(["gh", "release", "download", "v\(version)", "--repo", "johnnychungg/LeanMac",
                      "--pattern", name, "--dir", workdir])
    if result.status != 0 {
        fail("Could not download \(name) (releases before 1.7.0 have none): \(result.error.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
    return (workdir as NSString).appendingPathComponent(name)
}

func dsymUUIDs(_ dwarf: String) -> Set<String> {
    var uuids = Set<String>()
    for line in runChecked(["dwarfdump", "--uuid", dwarf]).split(separator: "\n") where line.hasPrefix("UUID:") {
        let fields = line.split(separator: " ")
        if fields.count > 1 { uuids.insert(fields[1].uppercased()) }
    }
    return uuids
}

func int(_ value: Any?) -> Int? {
    (value as? NSNumber)?.intValue
}

func hex(_ value: Int) -> String { "0x" + String(value, radix: 16) }

func padded(_ text: String, _ width: Int, right: Bool = false) -> String {
    let padding = String(repeating: " ", count: max(0, width - text.count))
    return right ? padding + text : text + padding
}

// MARK: - Arguments

var positional: [String] = []
var dsymPath: String?
var rest = CommandLine.arguments.dropFirst()
while let argument = rest.popFirst() {
    if argument == "--dsym" {
        guard let value = rest.popFirst() else { fail("usage: symbolicate-crash.swift VERSION CRASH.ips [--dsym PATH]") }
        dsymPath = value
    } else if argument.hasPrefix("--dsym=") {
        dsymPath = String(argument.dropFirst("--dsym=".count))
    } else if argument == "-h" || argument == "--help" {
        print("usage: symbolicate-crash.swift VERSION CRASH.ips [--dsym PATH]")
        exit(0)
    } else {
        positional.append(argument)
    }
}
guard positional.count == 2 else {
    FileHandle.standardError.write(Data("usage: symbolicate-crash.swift VERSION CRASH.ips [--dsym PATH]\n".utf8))
    exit(2)
}
let version = positional[0]

// MARK: - Main

let (header, body) = loadIPS(positional[1])
let images = body["usedImages"] as? [[String: Any]] ?? []
guard let appIndex = images.firstIndex(where: { $0["name"] as? String == appImage }) else {
    fail("The report has no LeanMac image; nothing to symbolicate.")
}
let image = images[appIndex]
let crashedVersion = header["app_version"] as? String
if let crashedVersion, !crashedVersion.isEmpty, crashedVersion != version {
    FileHandle.standardError.write(Data("warning: the report says it crashed in \(crashedVersion), not \(version).\n".utf8))
}

let workdir = FileManager.default.temporaryDirectory.appendingPathComponent("leanmac-symbolicate-\(UUID().uuidString)").path
do {
    try FileManager.default.createDirectory(atPath: workdir, withIntermediateDirectories: false)
} catch {
    fail("Cannot create a temporary directory: \(error)")
}
workdirToRemove = workdir

let dwarf = dwarfFile(dsymPath ?? downloadDSYM(version: version, workdir: workdir), workdir: workdir)
let uuid = "\(image["uuid"] ?? "")".uppercased()
guard dsymUUIDs(dwarf).contains(uuid) else {
    fail("The dSYM does not match the crashed binary (UUID \(uuid)). Use the dSYM of the version that crashed.")
}

guard let base = int(image["base"]) else { fail("The LeanMac image has no base address.") }
let faulting = int(body["faultingThread"]) ?? 0
let threads = body["threads"] as? [[String: Any]] ?? []
let order = [faulting] + threads.indices.filter { $0 != faulting }
let exceptionType = (body["exception"] as? [String: Any])?["type"] as? String ?? "unknown exception"
let shownVersion = (crashedVersion?.isEmpty == false ? crashedVersion! : version)
print("# \(header["name"] as? String ?? appImage) \(shownVersion), \(exceptionType)")
let arch = (body["cpuType"] as? String ?? "arm64").lowercased().replacingOccurrences(of: "arm-64", with: "arm64")
for index in order where index < threads.count {
    let frames = threads[index]["frames"] as? [[String: Any]] ?? []
    let ours = frames.filter { int($0["imageIndex"]) == appIndex }
    if ours.isEmpty { continue }
    let addresses = ours.map { hex(base + (int($0["imageOffset"]) ?? 0)) }
    var resolved = runChecked(["atos", "-o", dwarf, "-arch", arch, "-l", hex(base)] + addresses)
        .split(separator: "\n", omittingEmptySubsequences: false).map(String.init).makeIterator()
    let label = index == faulting ? "crashed" : "thread"
    let name = threads[index]["name"] as? String ?? ""
    let title = "## Thread \(index) (\(label)) \(name)"
    print("\n" + String(title.reversed().drop(while: { $0.isWhitespace }).reversed()))
    for (number, frame) in frames.enumerated() {
        let imageIndex = int(frame["imageIndex"])
        let imageName = imageIndex.flatMap { $0 >= 0 && $0 < images.count ? images[$0]["name"] as? String ?? "?" : nil } ?? "?"
        let location = imageIndex == appIndex ? (resolved.next() ?? "?") : (frame["symbol"] as? String ?? "")
        print("\(padded(String(number), 3, right: true)) \(padded(imageName, 24)) \(location)")
    }
}
try? FileManager.default.removeItem(atPath: workdir)
