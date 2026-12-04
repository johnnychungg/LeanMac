// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Security
import LeanDomain

/// Verifies a downloaded release and swaps it in for the running app. User level only: no root, no helper.
///
/// The decisive check is `SecStaticCodeCheckValidity` against the RUNNING app's own designated requirement.
/// For a self-signed identity that pins the maintainer's certificate, so a bundle signed by anybody else is refused,
/// and the Accessibility permission (tied to that same requirement) survives the update.
public struct BundleUpdateInstaller: UpdateInstalling {
    private let bundleURL: URL

    public init(bundleURL: URL = Bundle.main.bundleURL) { self.bundleURL = bundleURL }

    public func installBlocker() -> String? {
        let path = bundleURL.path
        guard path.hasSuffix(".app") else { return "LeanMac is not running from an app bundle." }
        if path.contains("AppTranslocation") { return "LeanMac is running from a quarantined location. Move it to /Applications first." }
        let parent = bundleURL.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: parent) else { return "The folder \(parent) is not writable by you." }
        return nil
    }

    public func prepare(archive: URL, expectedVersion: SemanticVersion, expectedBuild: Int, workDirectory: URL) throws -> URL {
        let extractDir = workDirectory.appendingPathComponent("extracted", isDirectory: true)
        try? FileManager.default.removeItem(at: extractDir)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        if archive.pathExtension.lowercased() == "dmg" {
            let mountDir = workDirectory.appendingPathComponent("mounted", isDirectory: true)
            try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let attach = Shell.runner.execute("/usr/bin/hdiutil", arguments: ["attach", "-readonly", "-nobrowse", "-mountpoint", mountDir.path, archive.path], timeout: 120)
            guard attach.exitCode == 0 else { throw UpdateError.invalidBundle("The disk image could not be mounted.") }
            defer { _ = Shell.runner.execute("/usr/bin/hdiutil", arguments: ["detach", mountDir.path], timeout: 120) }
            let source = mountDir.appendingPathComponent("LeanMac.app", isDirectory: true)
            guard (try? source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else {
                throw UpdateError.invalidBundle("The disk image does not contain a valid app.")
            }
            let copy = Shell.runner.execute("/usr/bin/ditto", arguments: [source.path, extractDir.appendingPathComponent("LeanMac.app").path], timeout: 120)
            guard copy.exitCode == 0 else { throw UpdateError.invalidBundle("The app could not be copied from the disk image.") }
        } else {
            let result = Shell.runner.execute("/usr/bin/ditto", arguments: ["-x", "-k", archive.path, extractDir.path], timeout: 120)
            guard result.exitCode == 0 else { throw UpdateError.invalidBundle("The archive could not be unpacked.") }
        }

        let entries = (try? FileManager.default.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: [.isSymbolicLinkKey])) ?? []
        let apps = entries.filter { $0.pathExtension == "app" }
        guard apps.count == 1, let app = apps.first,
              (try? app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
            throw UpdateError.invalidBundle("The archive must contain exactly one app.")
        }

        guard let info = Bundle(url: app)?.infoDictionary,
              info["CFBundleIdentifier"] as? String == UpdateConfig.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == expectedVersion.description,
              (info["CFBundleVersion"] as? String).flatMap(Int.init) == expectedBuild else {
            throw UpdateError.invalidBundle("The app inside the archive is not the announced release.")
        }
        try verifySignature(of: app)
        return app
    }

    private func verifySignature(of app: URL) throws {
        var selfCode: SecCode?
        var selfStatic: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode,
              SecCodeCopyStaticCode(selfCode, [], &selfStatic) == errSecSuccess, let selfStatic,
              SecCodeCopyDesignatedRequirement(selfStatic, [], &requirement) == errSecSuccess,
              let requirement else {
            throw UpdateError.invalidBundle("The running app has no usable code signature.")
        }
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &staticCode) == errSecSuccess, let staticCode else {
            throw UpdateError.invalidBundle("The new app could not be read.")
        }
        let flags = SecCSFlags(rawValue: UInt32(kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures))
        var error: Unmanaged<CFError>?
        guard SecStaticCodeCheckValidityWithErrors(staticCode, flags, requirement, &error) == errSecSuccess else {
            throw UpdateError.invalidBundle("The new app is not signed by the same identity as this one.")
        }
    }

    public func installAndRelaunch(newApp: URL, workDirectory: URL) throws {
        if let reason = installBlocker() { throw UpdateError.cannotInstall(reason) }
        let script = workDirectory.appendingPathComponent("install-update.sh")
        try Self.scriptSource.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        let transaction = workDirectory.lastPathComponent
        guard UUID(uuidString: transaction) != nil else { throw UpdateError.cannotInstall("Invalid update directory.") }
        process.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), newApp.path,
                             bundleURL.path, workDirectory.path, transaction]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    public static func acknowledgeLaunch(arguments: [String] = CommandLine.arguments) {
        guard let flag = arguments.firstIndex(of: "--leanmac-update-transaction"),
              arguments.indices.contains(flag + 1),
              let id = UUID(uuidString: arguments[flag + 1]) else { return }
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/LeanMac/Updates", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
        guard let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true else { return }
        let marker = directory.appendingPathComponent("launched")
        try? Data(id.uuidString.utf8).write(to: marker, options: .atomic)
    }

    /// Static text: every value arrives as an argument, nothing is interpolated into the script.
    /// It waits for the old process to exit first (the single-instance guard would kill an early new copy),
    /// keeps the old bundle until the new one is running, and puts it back if the copy fails.
    static let scriptSource = """
    #!/bin/bash
    # SPDX-License-Identifier: GPL-3.0-only
    set -u
    umask 077
    PID="$1"; NEW="$2"; DEST="$3"; WORK="$4"; TOKEN="$5"
    LOG="$HOME/Library/Logs/LeanMac/update-install.log"
    /bin/mkdir -p "$(/usr/bin/dirname "$LOG")"
    exec >>"$LOG" 2>&1
    for ((i=0; i<100; i++)); do /bin/kill -0 "$PID" 2>/dev/null || break; /bin/sleep 0.3; done
    /bin/kill -0 "$PID" 2>/dev/null && { echo "LeanMac did not quit for update"; exit 1; }
    TRANSACTION=$(/usr/bin/mktemp -d "$(/usr/bin/dirname "$DEST")/.leanmac-update.XXXXXX") || exit 1
    BACKUP="$TRANSACTION/Previous.app"
    STAGED="$TRANSACTION/Candidate.app"
    if ! /usr/bin/ditto "$NEW" "$STAGED"; then
        echo "Could not stage updated app"
        /bin/rm -rf "$TRANSACTION"
        /usr/bin/open "$DEST"
        exit 1
    fi
    /bin/mv "$DEST" "$BACKUP" || { echo "Could not preserve current app"; /usr/bin/open "$DEST"; exit 1; }
    if /bin/mv "$STAGED" "$DEST" && /usr/bin/open -n -a "$DEST" --args --leanmac-update-transaction "$TOKEN"; then
        for ((i=0; i<60; i++)); do
            if [ "$(/bin/cat "$WORK/launched" 2>/dev/null)" = "$TOKEN" ]; then
                /bin/rm -rf "$TRANSACTION" "$NEW"
                exit 0
            fi
            /bin/sleep 0.5
        done
    fi
    echo "Updated app did not confirm startup; restoring previous app"
    if { [ ! -e "$DEST" ] || /bin/mv "$DEST" "$TRANSACTION/Failed.app"; } && /bin/mv "$BACKUP" "$DEST"; then
        /usr/bin/open "$DEST"
        /bin/rm -rf "$TRANSACTION"
    else
        echo "Automatic restore failed; previous app retained at $BACKUP"
    fi
    exit 1
    """
}
