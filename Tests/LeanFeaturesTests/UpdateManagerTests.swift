// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import Testing
@testable import LeanFeatures
import LeanDomain

@Suite("UpdateManager")
@MainActor
struct UpdateManagerTests {
    private final class FakeFetcher: UpdateFetching, @unchecked Sendable {
        var manifest = Data(), signature = Data(), archive = Data("zip-bytes".utf8)
        var fetchCount = 0
        var downloadDelayNanos: UInt64 = 0
        var downloadError: UpdateError?
        func fetchData(_ url: URL, maxBytes: Int) async throws -> Data {
            fetchCount += 1
            if url == UpdateConfig.manifestURL {
                #expect(maxBytes == UpdateConfig.maxManifestBytes)
                return manifest
            }
            #expect(url == UpdateConfig.signatureURL)
            #expect(maxBytes == UpdateConfig.maxSignatureBytes)
            return signature
        }
        func download(_ url: URL, into directory: URL, maxBytes: Int) async throws -> URL {
            if downloadDelayNanos > 0 { try? await Task.sleep(nanoseconds: downloadDelayNanos) }
            if let downloadError { throw downloadError }
            let file = directory.appendingPathComponent("a.zip")
            try archive.write(to: file)
            return file
        }
    }
    private final class FakeInstaller: UpdateInstalling, @unchecked Sendable {
        var blocker: String?
        var prepareError: UpdateError?
        var prepared = false, launched = false, preparedOnMainThread = true
        func installBlocker() -> String? { blocker }
        func prepare(archive: URL, expectedVersion: SemanticVersion, expectedBuild: Int, workDirectory: URL) throws -> URL {
            if let prepareError { throw prepareError }
            prepared = true
            preparedOnMainThread = Thread.isMainThread
            return workDirectory
        }
        func installAndRelaunch(newApp: URL, workDirectory: URL) throws { launched = true }
    }

    @MainActor private final class QuitCounter { var count = 0; var idle = true }

    private struct Rig {
        let manager: UpdateManager
        let quits: QuitCounter
        let fetcher: FakeFetcher
        let installer: FakeInstaller
        let defaults: UserDefaults
    }

    private func rig(version: String = "1.2.0", archive: String = "zip-bytes", enabled: Bool = true) -> Rig {
        let key = Curve25519.Signing.PrivateKey()
        let fetcher = FakeFetcher()
        let sha = UpdateVerifier.sha256Hex(Data(archive.utf8))
        let json = """
        {"version":"\(version)","build":2,"minimumSystemVersion":"14.0",
         "url":"https://github.com/johnnychungg/LeanMac/releases/download/v\(version)/LeanMac-\(version).zip","sha256":"\(sha)"}
        """
        fetcher.manifest = Data(json.utf8)
        fetcher.signature = Data(try! key.signature(for: fetcher.manifest).base64EncodedString().utf8)
        let installer = FakeInstaller()
        let defaults = UserDefaults(suiteName: "LeanMac.UpdateTests." + UUID().uuidString)!
        let services = UpdateServices(fetcher: fetcher, installer: installer, currentVersion: SemanticVersion(1, 0, 0), isEnabled: enabled)
        let quits = QuitCounter()
        let manager = UpdateManager(defaults: defaults, services: { services },
                                    publicKey: key.publicKey.rawRepresentation.base64EncodedString(),
                                    systemVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 5, patchVersion: 0),
                                    quit: { quits.count += 1 },
                                    isIdle: { quits.idle },
                                    workRoot: FileManager.default.temporaryDirectory.appendingPathComponent("leanmac-upd-\(UUID().uuidString)"))
        return Rig(manager: manager, quits: quits, fetcher: fetcher, installer: installer, defaults: defaults)
    }

    private func wait(_ manager: UpdateManager, until condition: (UpdateManager.State) -> Bool) async {
        for _ in 0..<200 where !condition(manager.state) { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    @Test func checkFindsNewerVersion() async {
        let r = rig()
        r.manager.checkNow()
        await wait(r.manager) { if case .available = $0 { return true } else { return false } }
        guard case .available(let m) = r.manager.state else { Issue.record("not available: \(r.manager.state)"); return }
        #expect(m.version == "1.2.0")
        #expect(r.defaults.string(forKey: "update_highest_verified_version") == "1.2.0")
    }

    @Test func releaseMetadataIsAllowedAndPagesIsRefused() {
        #expect(UpdateVerifier.isReleaseAsset(UpdateConfig.manifestURL))
        #expect(UpdateVerifier.isReleaseAsset(UpdateConfig.signatureURL))
        let oldFeed = URL(string: "https://johnnychungg.github.io/LeanMac/stable.json")!
        #expect(!UpdateVerifier.isAllowed(oldFeed))
    }

    @Test func previouslyVerifiedNewerVersionRejectsAnOlderSignedFeed() async {
        let r = rig(version: "1.2.0")
        r.defaults.set("1.3.0", forKey: "update_highest_verified_version")
        r.manager.checkNow()
        await wait(r.manager) { if case .failed = $0 { return true }; return false }
        guard case .failed = r.manager.state else { Issue.record("Expected stale feed to be rejected"); return }
        #expect(r.defaults.string(forKey: "update_highest_verified_version") == "1.3.0")
    }

    @Test func modifiedFeedManifestIsRejected() async {
        let r = rig()
        r.fetcher.manifest.append(0x20)
        r.manager.checkNow()
        await wait(r.manager) { if case .failed = $0 { return true }; return false }
        guard case .failed = r.manager.state else { Issue.record("Expected a signature failure"); return }
        #expect(r.fetcher.fetchCount == 2)
    }

    @Test func sameVersionIsUpToDate() async {
        let r = rig(version: "1.0.0")
        r.manager.checkNow()
        await wait(r.manager) { $0 == .upToDate }
        #expect(r.manager.state == .upToDate)
    }

    @Test func badSignatureReportsFailureOnlyWhenUserAsked() async {
        let r = rig()
        r.fetcher.signature = Data("AAAA".utf8)
        r.manager.checkNow()
        await wait(r.manager) { if case .failed = $0 { return true } else { return false } }
        guard case .failed = r.manager.state else { Issue.record("expected failure"); return }
        // A background check stays silent.
        let quiet = rig()
        quiet.fetcher.signature = Data("AAAA".utf8)
        quiet.manager.checkIfDue()
        await wait(quiet.manager) { $0 == .idle }
        #expect(quiet.manager.state == .idle)
    }

    @Test func backgroundChecksAreThrottledToOncePerHour() async {
        let r = rig(version: "1.0.0")
        r.manager.checkIfDue()
        await wait(r.manager) { $0 == .upToDate }
        let first = r.fetcher.fetchCount
        r.manager.checkIfDue()
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(r.fetcher.fetchCount == first)
        r.manager.checkIfDue(now: Date().addingTimeInterval(UpdateConfig.checkIntervalSeconds + 1))
        await wait(r.manager) { $0 == .upToDate }
        #expect(r.fetcher.fetchCount > first)
    }

    @Test func disabledOrAutoOffNeverChecks() async {
        let off = rig(enabled: false)
        off.manager.checkNow(); off.manager.checkIfDue()
        #expect(off.fetcher.fetchCount == 0)
        let manual = rig()
        manual.manager.autoCheckEnabled = false
        manual.manager.checkIfDue()
        #expect(manual.fetcher.fetchCount == 0)
    }

    @Test func installNeedsUserActionAndRunsEveryCheck() async {
        let r = rig()
        r.manager.checkNow()
        await wait(r.manager) { if case .available = $0 { return true } else { return false } }
        #expect(!r.installer.prepared && !r.installer.launched)       // nothing happens without the user's click
        r.manager.installAvailable()
        await wait(r.manager) { _ in r.installer.launched }
        #expect(r.installer.prepared && r.installer.launched, "state: \(r.manager.state)")
        #expect(!r.installer.preparedOnMainThread)     // hashing and verifying must not stall the main thread
    }

    @Test func checksumMismatchAndIdentityMismatchInstallNothing() async {
        let tampered = rig()
        tampered.fetcher.archive = Data("other-bytes".utf8)
        tampered.manager.checkNow()
        await wait(tampered.manager) { if case .available = $0 { return true } else { return false } }
        tampered.manager.installAvailable()
        await wait(tampered.manager) { if case .failed = $0 { return true } else { return false } }
        #expect(!tampered.installer.prepared && !tampered.installer.launched)

        let foreign = rig()
        foreign.installer.prepareError = .invalidBundle("different identity")
        foreign.manager.checkNow()
        await wait(foreign.manager) { if case .available = $0 { return true } else { return false } }
        foreign.manager.installAvailable()
        await wait(foreign.manager) { if case .failed = $0 { return true } else { return false } }
        #expect(!foreign.installer.launched)
    }

    @Test func blockedInstallFallsBackWithoutDownloading() async {
        let r = rig()
        r.installer.blocker = "not writable"
        r.manager.checkNow()
        await wait(r.manager) { if case .available = $0 { return true } else { return false } }
        r.manager.installAvailable()
        #expect(r.manager.state == .failed("not writable"))
        #expect(!r.installer.prepared)
    }

    @Test func skippedVersionIsNotOfferedAgainInBackground() async {
        let r = rig()
        r.manager.checkNow()
        await wait(r.manager) { if case .available = $0 { return true } else { return false } }
        r.manager.skipAvailableVersion()
        r.manager.checkIfDue(now: Date().addingTimeInterval(UpdateConfig.checkIntervalSeconds + 1))
        await wait(r.manager) { $0 == .upToDate }
        #expect(r.manager.state == .upToDate)
    }

    // MARK: - Automatic install (ADR 0005)

    private func isAvailable(_ state: UpdateManager.State) -> Bool {
        if case .available = state { return true } else { return false }
    }

    @Test func launchCheckRunsEvenRightAfterAnotherCheck() async {
        let r = rig(version: "1.0.0")
        r.manager.checkIfDue()
        await wait(r.manager) { $0 == .upToDate }
        let first = r.fetcher.fetchCount
        r.manager.checkOnLaunch()
        await wait(r.manager) { _ in r.fetcher.fetchCount > first }
        #expect(r.fetcher.fetchCount > first)
    }

    @Test func backgroundCheckInstallsAndRestartsWhilePopoverIsClosed() async {
        let r = rig()
        r.manager.checkOnLaunch()
        await wait(r.manager) { _ in r.quits.count > 0 }
        #expect(r.installer.prepared && r.installer.launched)
        #expect(r.quits.count == 1)
        #expect(r.defaults.string(forKey: "update_installing_version") == "1.2.0")
    }

    @Test func openPopoverDefersTheInstallUntilItCloses() async {
        let r = rig()
        r.manager.setPopoverVisible(true)
        r.manager.checkIfDue()
        await wait(r.manager) { isAvailable($0) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(!r.installer.prepared && r.quits.count == 0)
        r.manager.setPopoverVisible(false)
        await wait(r.manager) { _ in r.quits.count > 0 }
        #expect(r.installer.launched && r.quits.count == 1)
    }

    @Test func popoverOpenedDuringDownloadWaitsBeforeRestart() async {
        let r = rig()
        r.fetcher.downloadDelayNanos = 100_000_000
        r.manager.checkOnLaunch()
        await wait(r.manager) { $0 == .downloading }
        r.manager.setPopoverVisible(true)
        await wait(r.manager) { if case .readyToRestart = $0 { return true } else { return false } }
        guard case .readyToRestart = r.manager.state else { Issue.record("state: \(r.manager.state)"); return }
        #expect(r.installer.prepared && !r.installer.launched && r.quits.count == 0)
        r.manager.setPopoverVisible(false)
        await wait(r.manager) { _ in r.quits.count > 0 }
        #expect(r.installer.launched && r.quits.count == 1)
    }

    @Test func restartNowInstallsAPreparedUpdate() async {
        let r = rig()
        r.fetcher.downloadDelayNanos = 100_000_000
        r.manager.checkOnLaunch()
        await wait(r.manager) { $0 == .downloading }
        r.manager.setPopoverVisible(true)
        await wait(r.manager) { if case .readyToRestart = $0 { return true } else { return false } }
        r.manager.restartNow()
        await wait(r.manager) { _ in r.quits.count > 0 }
        #expect(r.installer.launched && r.quits.count == 1)
    }

    @Test func autoInstallOffOnlyNotifies() async {
        let r = rig()
        r.manager.autoInstallEnabled = false
        r.manager.checkOnLaunch()
        await wait(r.manager) { isAvailable($0) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(!r.installer.prepared && r.quits.count == 0)
        #expect(r.defaults.string(forKey: "update_notified_version") == "1.2.0")
        #expect(r.defaults.object(forKey: "update_auto_install") as? Bool == false)
    }

    @Test func blockedAutoInstallFallsBackToNotification() async {
        let r = rig()
        r.installer.blocker = "not writable"
        r.manager.checkOnLaunch()
        await wait(r.manager) { isAvailable($0) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(isAvailable(r.manager.state))
        #expect(!r.installer.prepared && r.quits.count == 0)
        #expect(r.defaults.string(forKey: "update_notified_version") == "1.2.0")
    }

    @Test func failedAutoInstallIsNotRetriedForTheSameVersion() async {
        let r = rig()
        r.installer.prepareError = .invalidBundle("different identity")
        r.manager.checkOnLaunch()
        await wait(r.manager) { _ in r.defaults.string(forKey: "update_auto_install_failed_version") != nil }
        #expect(r.defaults.string(forKey: "update_auto_install_failed_version") == "1.2.0")
        #expect(isAvailable(r.manager.state))      // the Install button stays available
        r.installer.prepareError = nil
        r.manager.checkOnLaunch()
        await wait(r.manager) { isAvailable($0) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(!r.installer.prepared && r.quits.count == 0)
    }

    @Test func completedUpdateIsAnnouncedOnce() {
        let r = rig()
        r.defaults.set("1.0.0", forKey: "update_installing_version")
        r.manager.announceCompletedUpdate()
        #expect(r.defaults.string(forKey: "update_installing_version") == nil)
        let failed = rig()
        failed.defaults.set("1.2.0", forKey: "update_installing_version")    // still running 1.0.0: the swap rolled back
        failed.manager.announceCompletedUpdate()
        #expect(failed.defaults.string(forKey: "update_installing_version") == nil)
    }

    @Test func rolledBackUpdateIsNotInstalledAgainAutomatically() async {
        let r = rig(version: "1.2.0")
        r.defaults.set("1.2.0", forKey: "update_installing_version")    // still running 1.0.0: the swap rolled back
        r.manager.announceCompletedUpdate()
        #expect(r.defaults.string(forKey: "update_auto_install_failed_version") == "1.2.0")
        r.manager.checkOnLaunch()
        await wait(r.manager) { isAvailable($0) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(!r.installer.prepared && r.quits.count == 0)
        #expect(isAvailable(r.manager.state))      // the Install button stays available
    }

    @Test func busyAppDefersTheRestart() async {
        let r = rig()
        r.quits.idle = false
        r.manager.checkOnLaunch()
        await wait(r.manager) { if case .readyToRestart = $0 { return true } else { return false } }
        #expect(r.installer.prepared && !r.installer.launched && r.quits.count == 0)
        r.quits.idle = true
        r.manager.setPopoverVisible(false)
        await wait(r.manager) { _ in r.quits.count > 0 }
        #expect(r.installer.launched && r.quits.count == 1)
    }

    @Test func turningAutoInstallOffStopsAWaitingRestart() async {
        let r = rig()
        r.fetcher.downloadDelayNanos = 100_000_000
        r.manager.checkOnLaunch()
        await wait(r.manager) { $0 == .downloading }
        r.manager.setPopoverVisible(true)
        await wait(r.manager) { if case .readyToRestart = $0 { return true } else { return false } }
        r.manager.autoInstallEnabled = false
        r.manager.setPopoverVisible(false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(!r.installer.launched && r.quits.count == 0)
        r.manager.restartNow()       // the button still works
        await wait(r.manager) { _ in r.quits.count > 0 }
        #expect(r.quits.count == 1)
    }

    @Test func networkFailureIsRetriedButABadBundleIsNot() async {
        let r = rig()
        r.fetcher.downloadError = .network("offline")
        r.manager.checkOnLaunch()
        await wait(r.manager) { _ in r.defaults.string(forKey: "update_notified_version") != nil }
        #expect(r.defaults.string(forKey: "update_auto_install_failed_version") == nil)
        r.fetcher.downloadError = nil
        r.manager.checkOnLaunch()
        await wait(r.manager) { _ in r.quits.count > 0 }
        #expect(r.installer.launched && r.quits.count == 1)
    }
}
