// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import AppKit
import Combine
import LeanDomain

/// Checks for a newer release and installs it.
///
/// Checks run at launch, then at most once an hour (a low-priority timer and opening the popover).
/// With "Install updates automatically" on (the default), a release found by a background check is downloaded,
/// verified and installed while the popover is closed; the app restarts and reports the new version (ADR 0005).
/// Otherwise the user is notified and installs from Settings. Nothing is installed without the signature and
/// code-signature checks in `UpdateVerifier` / `UpdateInstalling`.
@MainActor
public final class UpdateManager: ObservableObject {
    public static let shared = UpdateManager()

    public enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(UpdateManifest)
        case needsNewerSystem(UpdateManifest)
        case downloading
        case installing
        /// Downloaded and verified by an automatic install; it restarts when the popover closes.
        case readyToRestart(UpdateManifest)
        case failed(String)
    }

    @Published public private(set) var state: State = .idle
    @Published public var autoCheckEnabled: Bool {
        didSet { defaults.set(autoCheckEnabled, forKey: Keys.autoCheck) }
    }
    @Published public var autoInstallEnabled: Bool {
        didSet { defaults.set(autoInstallEnabled, forKey: Keys.autoInstall) }
    }

    private enum Keys {
        static let autoCheck = "update_auto_check"
        static let autoInstall = "update_auto_install"
        static let lastCheck = "update_last_check"
        static let skipped = "update_skipped_version"
        static let notified = "update_notified_version"
        static let lastFailure = "update_last_failure"
        static let highestVerifiedVersion = "update_highest_verified_version"
        static let autoInstallFailed = "update_auto_install_failed_version"
        static let installing = "update_installing_version"
    }

    private struct Prepared {
        let manifest: UpdateManifest
        let newApp: URL
        let work: URL
        let automatic: Bool
    }

    private let defaults: UserDefaults
    private let services: () -> UpdateServices
    private let publicKey: String
    private let systemVersion: SemanticVersion
    private let workRoot: URL
    private let quit: @MainActor () -> Void
    private let isIdle: @MainActor () -> Bool
    private var idleRetry: DispatchWorkItem?
    private var task: Task<Void, Never>?
    private var timer: Timer?
    private var popoverVisible = false
    /// A background check found a release that should install automatically once the popover is closed.
    private var pendingAutoInstall = false
    private var prepared: Prepared?

    public init(defaults: UserDefaults = .standard,
                services: @escaping () -> UpdateServices = { UpdateServices.current },
                publicKey: String = UpdateConfig.publicKeyBase64,
                systemVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
                quit: @escaping @MainActor () -> Void = { NSApp.terminate(nil) },
                isIdle: @escaping @MainActor () -> Bool = { UpdateManager.appIsIdle() },
                workRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/LeanMac/Updates", isDirectory: true)) {
        self.quit = quit
        self.isIdle = isIdle
        self.workRoot = workRoot
        self.defaults = defaults
        self.services = services
        self.publicKey = publicKey
        self.systemVersion = SemanticVersion(systemVersion.majorVersion, systemVersion.minorVersion, systemVersion.patchVersion)
        autoCheckEnabled = (defaults.object(forKey: Keys.autoCheck) as? Bool) ?? true
        autoInstallEnabled = (defaults.object(forKey: Keys.autoInstall) as? Bool) ?? true
    }

    public var isAvailableInThisBuild: Bool { services().isEnabled && !publicKey.isEmpty }
    public var currentVersion: String { services().currentVersion.description }
    public var currentBuild: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
    public var installBlocker: String? { services().installer.installBlocker() }

    // MARK: - Scheduling

    /// Called once at launch (after a short delay): reports a finished update, checks now, then starts the hourly timer.
    public func start() {
        announceCompletedUpdate()
        checkOnLaunch()
        guard timer == nil, isAvailableInThisBuild else { return }
        let timer = Timer(timeInterval: UpdateConfig.checkIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.continueAutoInstall()
                self?.checkIfDue()
            }
        }
        timer.tolerance = 600     // let macOS coalesce the wake-up with other work
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The popover is the user's working surface: an automatic install never quits the app while it is open.
    public func setPopoverVisible(_ visible: Bool) {
        popoverVisible = visible
        if !visible { continueAutoInstall() }
    }

    // MARK: - Checking

    /// Every launch checks, whatever the time of the last check.
    public func checkOnLaunch() {
        guard isAvailableInThisBuild, autoCheckEnabled, !isBusy else { return }
        check(userInitiated: false)
    }

    /// Called by the timer and when the popover opens. Does nothing unless an hour has passed.
    public func checkIfDue(now: Date = Date()) {
        guard isAvailableInThisBuild, autoCheckEnabled, !isBusy else { return }
        let last = defaults.object(forKey: Keys.lastCheck) as? Date ?? .distantPast
        // A little slack so the hourly timer (which may fire slightly early) is not skipped for a whole hour.
        guard now.timeIntervalSince(last) >= UpdateConfig.checkIntervalSeconds - 300 else { return }
        // An offline Mac must not retry on every popover open.
        let lastFailure = defaults.object(forKey: Keys.lastFailure) as? Date ?? .distantPast
        guard now.timeIntervalSince(lastFailure) >= UpdateConfig.failureBackoffSeconds else { return }
        check(userInitiated: false)
    }

    public func checkNow() {
        guard isAvailableInThisBuild, !isBusy else { return }
        check(userInitiated: true)
    }

    private var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing, .readyToRestart: return true
        default: return false
        }
    }

    private func check(userInitiated: Bool) {
        let services = services()
        let key = publicKey
        let system = systemVersion
        let skipped = defaults.string(forKey: Keys.skipped).flatMap { SemanticVersion($0) }
        let highestVerified = defaults.string(forKey: Keys.highestVerifiedVersion).flatMap { SemanticVersion($0) }
        state = .checking
        task = Task { [weak self] in
            do {
                let manifest = try await services.fetcher.fetchData(UpdateConfig.manifestURL, maxBytes: UpdateConfig.maxManifestBytes)
                let signature = try await services.fetcher.fetchData(UpdateConfig.signatureURL, maxBytes: UpdateConfig.maxSignatureBytes)
                let decision = try UpdateVerifier.evaluate(
                    manifestData: manifest, signatureBase64: String(decoding: signature, as: UTF8.self), publicKeyBase64: key,
                    currentVersion: services.currentVersion, systemVersion: system,
                    skipped: userInitiated ? nil : skipped, minimumSeenVersion: highestVerified)
                self?.finishCheck(decision, userInitiated: userInitiated)
            } catch {
                self?.failCheck(error, userInitiated: userInitiated)
            }
        }
    }

    private func finishCheck(_ decision: UpdateDecision, userInitiated: Bool) {
        defaults.set(Date(), forKey: Keys.lastCheck)
        switch decision {
        case .upToDate:
            state = .upToDate
        case .skipped(let version):
            defaults.set(version.description, forKey: Keys.highestVerifiedVersion)
            state = .upToDate
        case .needsNewerSystem(let manifest):
            defaults.set(manifest.version, forKey: Keys.highestVerifiedVersion)
            state = .needsNewerSystem(manifest)
        case .available(let manifest):
            defaults.set(manifest.version, forKey: Keys.highestVerifiedVersion)
            state = .available(manifest)
            // "Check now" leaves the choice to the user; the Install button is right there.
            guard !userInitiated else { return }
            if canInstallAutomatically(manifest) {
                pendingAutoInstall = true
                continueAutoInstall()
            } else {
                notifyAvailable(manifest)
            }
        }
    }

    private func canInstallAutomatically(_ manifest: UpdateManifest) -> Bool {
        autoInstallEnabled
            && services().installer.installBlocker() == nil
            && defaults.string(forKey: Keys.autoInstallFailed) != manifest.version
    }

    private func notifyAvailable(_ manifest: UpdateManifest) {
        guard defaults.string(forKey: Keys.notified) != manifest.version else { return }
        defaults.set(manifest.version, forKey: Keys.notified)
        Notifier.send(title: tr("LeanMac update available"),
                      body: tr("Version \(manifest.version) is ready. Open LeanMac settings to install it."), sound: false)
    }

    private func failCheck(_ error: Error, userInitiated: Bool) {
        appLog("Update check failed: \(error)")
        defaults.set(Date(), forKey: Keys.lastFailure)
        // A background check that fails stays silent; only an explicit "Check now" reports the problem.
        state = userInitiated ? .failed(Self.message(for: error)) : .idle
    }

    // MARK: - Installing

    /// Advances a pending automatic install: download and verify while the popover is closed, then restart
    /// once LeanMac is idle (no other window open, no Cleaner work running).
    private func continueAutoInstall() {
        guard !popoverVisible, autoInstallEnabled else { return }
        if case .readyToRestart = state, let prepared {
            guard isIdle() else { retryWhenIdle(); return }
            restart(into: prepared)
            return
        }
        guard pendingAutoInstall, case .available = state else { return }
        pendingAutoInstall = false
        install(automatic: true)
    }

    /// Starts the download and install after the user pressed the button.
    public func installAvailable() {
        install(automatic: false)
    }

    /// Restarts into an update that is already downloaded and verified ("Restart now" button).
    public func restartNow() {
        guard case .readyToRestart = state, let prepared else { return }
        restart(into: prepared)
    }

    private func install(automatic: Bool) {
        guard case .available(let manifest) = state, let version = manifest.semanticVersion else { return }
        let services = services()
        let root = workRoot
        if let reason = services.installer.installBlocker() {
            if automatic { notifyAvailable(manifest) } else { state = .failed(reason) }
            return
        }
        state = .downloading
        task = Task { [weak self] in
            do {
                let work = try Self.makeWorkDirectory(in: root)
                let zip = try await services.fetcher.download(manifest.url, into: work, maxBytes: UpdateConfig.maxArchiveBytes)
                self?.state = .installing
                // Hashing up to 100 MB, unpacking and the code-signature check are heavy: never on the main thread
                // (the keyboard event tap lives on its run loop).
                let expected = manifest.sha256.lowercased()
                let newApp = try await Task.detached(priority: automatic ? .utility : .userInitiated) {
                    let bytes = try Data(contentsOf: zip, options: .mappedIfSafe)
                    guard UpdateVerifier.sha256Hex(bytes) == expected else { throw UpdateError.checksumMismatch }
                    return try services.installer.prepare(archive: zip, expectedVersion: version, expectedBuild: manifest.build, workDirectory: work)
                }.value
                self?.finishPreparing(Prepared(manifest: manifest, newApp: newApp, work: work, automatic: automatic), automatic: automatic)
            } catch {
                self?.failInstall(error, manifest: manifest, automatic: automatic)
            }
        }
    }

    private func finishPreparing(_ ready: Prepared, automatic: Bool) {
        // The popover may have opened during the download: wait until it closes, never quit under the user.
        if automatic, popoverVisible || !isIdle() || !autoInstallEnabled {
            prepared = ready
            state = .readyToRestart(ready.manifest)
            if !popoverVisible { retryWhenIdle() }
            return
        }
        restart(into: ready)
    }

    /// Something else is in use (a window, a Cleaner job): look again in a minute.
    private func retryWhenIdle() {
        guard idleRetry == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.idleRetry = nil
                self?.continueAutoInstall()
            }
        }
        idleRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }

    /// True when quitting would not interrupt the user: only the status item is on screen and no Cleaner job runs.
    public static func appIsIdle() -> Bool {
        let cleaner = SystemCleanerManager.shared
        if cleaner.isCleaningJunk || cleaner.isUninstalling || !cleaner.trashingFileIDs.isEmpty { return false }
        if EffectsManager.shared.isWorking { return false }
        return !NSApp.windows.contains { $0.isVisible && !String(describing: type(of: $0)).contains("StatusBarWindow") }
    }

    private func restart(into ready: Prepared) {
        prepared = nil
        state = .installing
        let installer = services().installer
        idleRetry?.cancel()
        idleRetry = nil
        task = Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try installer.installAndRelaunch(newApp: ready.newApp, workDirectory: ready.work)
                }.value
                self?.defaults.set(ready.manifest.version, forKey: Keys.installing)
                self?.quit()
            } catch {
                self?.failInstall(error, manifest: ready.manifest, automatic: ready.automatic)
            }
        }
    }

    private func failInstall(_ error: Error, manifest: UpdateManifest, automatic: Bool) {
        appLog("Update install failed: \(error)")
        guard automatic else {
            state = .failed(Self.message(for: error))
            return
        }
        // A network drop is retried by the next check. Anything else would fail again: do not re-download this
        // version on every check; the user can still press Install.
        if !Self.isTransient(error) { defaults.set(manifest.version, forKey: Keys.autoInstallFailed) }
        state = .available(manifest)
        notifyAvailable(manifest)
    }

    /// After a restart into a new version, tell the user once what happened.
    public func announceCompletedUpdate() {
        guard let version = defaults.string(forKey: Keys.installing) else { return }
        defaults.removeObject(forKey: Keys.installing)
        guard version == currentVersion else {
            // The swap or the new copy's startup failed and the old copy was restored. Installing the same version
            // again would quit and roll back in a loop, so it is not retried automatically; Install still works.
            appLog("Update to \(version) did not start; running \(currentVersion)")
            defaults.set(version, forKey: Keys.autoInstallFailed)
            return
        }
        Notifier.send(title: tr("LeanMac updated"), body: tr("LeanMac is now on version \(version)."), sound: false)
    }

    public func skipAvailableVersion() {
        guard case .available(let manifest) = state else { return }
        defaults.set(manifest.version, forKey: Keys.skipped)
        pendingAutoInstall = false
        state = .idle
    }

    public func openReleasePage() {
        let url: URL?
        switch state {
        case .available(let m), .needsNewerSystem(let m), .readyToRestart(let m):
            url = m.notesURL ?? URL(string: "https://github.com/\(UpdateConfig.owner)/\(UpdateConfig.repository)/releases")
        default: url = URL(string: "https://github.com/\(UpdateConfig.owner)/\(UpdateConfig.repository)/releases")
        }
        if let url, UpdateVerifier.isAllowed(url) { NSWorkspace.shared.open(url) }
    }

    // MARK: - Helpers

    /// `~/Library/Caches/LeanMac/Updates/<uuid>`, private to the user; older runs are removed first.
    private static func makeWorkDirectory(in root: URL) throws -> URL {
        try? FileManager.default.removeItem(at: root)
        let dir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    static func isTransient(_ error: Error) -> Bool {
        switch error as? UpdateError {
        case .network: return true
        case nil: return error is URLError
        default: return false
        }
    }

    static func message(for error: Error) -> String {
        switch error as? UpdateError {
        case .notConfigured: return tr("Updates are not set up in this build.")
        case .badSignature: return tr("The update information is not signed by LeanMac. Nothing was installed.")
        case .badManifest, .badURL: return tr("The update information is not valid.")
        case .tooLarge: return tr("The update is larger than allowed.")
        case .checksumMismatch: return tr("The download is damaged. Nothing was installed.")
        case .invalidBundle(let reason): return tr("The update was rejected: \(reason)")
        case .cannotInstall(let reason): return reason
        case .network: return tr("Could not reach GitHub. Try again later.")
        case nil: return tr("Update failed.")
        }
    }
}
