// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import LeanPlatform
import LeanDomain

@Suite("BundleUpdateInstaller")
struct BundleUpdateInstallerTests {
    @Test func rejectsInvalidDiskImage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let image = root.appendingPathComponent("bad.dmg")
        try Data("invalid disk image".utf8).write(to: image)
        #expect(throws: UpdateError.self) {
            try BundleUpdateInstaller().prepare(archive: image, expectedVersion: SemanticVersion(1, 0, 0), expectedBuild: 1, workDirectory: root)
        }
    }
    @Test func refusesToInstallOutsideAWritableApplicationsFolder() {
        #expect(BundleUpdateInstaller(bundleURL: URL(fileURLWithPath: "/usr/bin/true")).installBlocker() != nil)
        #expect(BundleUpdateInstaller(bundleURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/LeanMac.app")).installBlocker() != nil)
        #expect(BundleUpdateInstaller(bundleURL: URL(fileURLWithPath: "/System/Applications/LeanMac.app")).installBlocker() != nil)
    }

    @Test func relaunchScriptIsStaticAndSyntacticallyValid() throws {
        let script = BundleUpdateInstaller.scriptSource
        #expect(!script.contains("\\("))                       // no interpolation: values only arrive as arguments
        #expect(script.contains("kill -0 \"$PID\""))           // waits for the old process before swapping
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("leanmac-script-\(UUID().uuidString).sh")
        try script.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-n", url.path]
        try process.run(); process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func archiveWithoutAnAppIsRejected() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("leanmac-upd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("not a zip".utf8).write(to: dir.appendingPathComponent("a.zip"))
        Shell.runner = ProcessShellRunner()
        #expect(throws: UpdateError.self) {
            try BundleUpdateInstaller().prepare(archive: dir.appendingPathComponent("a.zip"),
                                                expectedVersion: SemanticVersion(1, 0, 0), expectedBuild: 1, workDirectory: dir)
        }
    }

    @Test(arguments: ["stage", "launch", "timeout"])
    func failedUpdateKeepsThePriorApp(failure: String) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let installed = root.appendingPathComponent("Installed.app")
        let candidate = root.appendingPathComponent("Updated.app")
        let contents = Data("original".utf8)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: false)
        try contents.write(to: installed.appendingPathComponent("fixture"))
        if failure != "stage" { try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: false) }
        let script = root.appendingPathComponent("test-swap.sh")
        let controlled = BundleUpdateInstaller.scriptSource
            .replacingOccurrences(of: "/usr/bin/open", with: failure == "timeout" ? "/usr/bin/true" : "/usr/bin/false")
            .replacingOccurrences(of: "/bin/sleep", with: "/usr/bin/true")
        try controlled.write(to: script, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, String(Int32.max), candidate.path, installed.path, root.path, UUID().uuidString]
        process.environment = ["HOME": root.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus != 0)
        #expect(try Data(contentsOf: installed.appendingPathComponent("fixture")) == contents)
    }
}
