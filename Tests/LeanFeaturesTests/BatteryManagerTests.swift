// SPDX-License-Identifier: GPL-3.0-only
import Testing
import Foundation
import LeanDomain
import LeanTestSupport
@testable import LeanFeatures

/// BatteryManager runs against fake ports: no battery, no SMC, no helper, no root.
@MainActor
@Suite("BatteryManager", .serialized)
struct BatteryManagerTests {
    private func snapshot(level: Int, plugged: Bool = true, charging: Bool = false) -> BatterySnapshot {
        var s = BatterySnapshot()
        s.currentCapacity = level
        s.maxCapacity = 100
        s.designCapacity = 5000
        s.nominalChargeCapacity = 4500
        s.cycleCount = 120
        s.isExternalConnected = plugged
        s.isCharging = charging
        s.voltage = 12.0
        s.amperageMilliamps = charging ? 1500 : 0
        s.temperatureCelsius = 31.5
        return s
    }

    private func waitUntil(_ timeout: TimeInterval = 3, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    @Test func readsASnapshotIntoPublishedState() {
        let reader = FakeBatteryReader(.snapshot(snapshot(level: 64, charging: true)))
        let manager = BatteryManager(services: .fake(reader: reader))
        manager.refreshBatteryInfo()
        #expect(manager.hasBattery)
        #expect(manager.currentLevel == 64)
        #expect(manager.isPluggedIn)
        #expect(manager.isCharging)
        #expect(manager.cycleCount == 120)
        #expect(manager.healthPercent == 90)
        #expect(abs(manager.temperature - 31.5) < 0.01)
        #expect(abs(manager.wattage - 18.0) < 0.01)
    }

    @Test func healthUsesTheDailyLogOnceItIsRead() async {
        var s = snapshot(level: 80)
        s.fullChargeCapacity = 4400
        s.designCycleCount = 1000
        let manager = BatteryManager(services: .fake(reader: FakeBatteryReader(.snapshot(s)),
                                                     healthReader: FakeBatteryHealthReader(95, dailyAverage: 4600)))
        manager.refreshBatteryInfo()
        #expect(manager.capacity == BatteryCapacity(design: 5000, fullCharge: 4400, nominal: 4500))
        #expect(manager.designCycleCount == 1000)
        #expect(manager.healthPercent == 88)
        #expect(manager.isHealthEstimated)
        await manager.refreshSystemHealth()
        // 4600 / 5000, not the 95 % macOS shows.
        #expect(manager.healthPercent == 92)
        #expect(!manager.isHealthEstimated)
        #expect(manager.capacity.wearPercent == 8)
        #expect(manager.capacity.systemPercent == 95)
    }

    @Test func healthIsEstimatedWithoutADailyLog() async {
        let manager = BatteryManager(services: .fake(reader: FakeBatteryReader(.snapshot(snapshot(level: 80))),
                                                     healthReader: FakeBatteryHealthReader(95)))
        manager.refreshBatteryInfo()
        await manager.refreshSystemHealth()
        #expect(manager.healthPercent == 90)
        #expect(manager.isHealthEstimated)
    }

    @Test func desktopMacReportsNoBattery() {
        let manager = BatteryManager(services: .fake(reader: FakeBatteryReader(.noBattery)))
        manager.refreshBatteryInfo()
        #expect(!manager.hasBattery)
        #expect(manager.isPluggedIn)
        #expect(manager.currentLevel == 100)
    }

    @Test func unavailableReadingKeepsPreviousValues() {
        let reader = FakeBatteryReader(.snapshot(snapshot(level: 42, plugged: false)))
        let manager = BatteryManager(services: .fake(reader: reader))
        manager.refreshBatteryInfo()
        reader.result = .unavailable
        manager.refreshBatteryInfo()
        #expect(manager.currentLevel == 42)
    }

    private final class RecordingNotifier: Notifying, @unchecked Sendable {
        private let lock = NSLock()
        private var titles: [String] = []
        func send(title: String, body: String, sound: Bool) { lock.lock(); titles.append(title); lock.unlock() }
        func lowBatteryAlerts() -> Int {
            lock.lock(); defer { lock.unlock() }
            return titles.filter { $0.contains("10%") }.count
        }
        func count(containing text: String) -> Int {
            lock.lock(); defer { lock.unlock() }
            return titles.filter { $0.contains(text) }.count
        }
        func externalDisplayAlerts() -> Int {
            lock.lock(); defer { lock.unlock() }
            return titles.filter { $0.contains("External display") }.count
        }
    }

    @Test func launchKeepsTheSavedChargeHistory() throws {
        let defaults = UserDefaults.standard
        let keys = ["battery_charge_history_v1", "battery_protection_enabled"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }

        for protection in [false, true] {
            let old = BatteryHistoryEntry(date: Date().addingTimeInterval(-86400), status: .init(
                percent: 55, limit: 80, pluggedIn: false, charging: false, adapterWatts: 0, failed: true))
            defaults.set(try JSONEncoder().encode([old]), forKey: keys[0])
            defaults.set(protection, forKey: keys[1])
            let manager = BatteryManager(services: .fake(reader: FakeBatteryReader(.snapshot(snapshot(level: 77, charging: true)))))
            #expect(manager.chargeHistory.first?.status == old.status)
            // No entry made up from the default state before the first battery reading.
            #expect(!manager.chargeHistory.contains { $0.status.percent == 100 })
            #expect(manager.chargeHistory.last?.status.percent == 77)
        }
    }

    @Test func sleepBlockerAlertFiresOnceAfterTheScreenIsOffOnBattery() {
        let notifier = RecordingNotifier()
        let previous = Notifier.sender
        Notifier.sender = notifier
        defer { Notifier.sender = previous }

        var s = snapshot(level: 90, plugged: false)
        s.isAdapterPhysicallyConnected = false
        let reader = FakeBatteryReader(.snapshot(s))
        let blockers = FakeSleepBlockerReader([SleepBlocker(appName: "Orca", pid: 4242)])
        let manager = BatteryManager(services: .fake(reader: reader, sleepBlockers: blockers))
        manager.isSmartAlertsEnabled = true
        manager.externalDisplayProbe = { ExternalDisplayState() }
        var asleep = true
        manager.displaysAsleepProbe = { asleep }

        manager.refreshBatteryInfo()
        manager.onBatterySince = Date().addingTimeInterval(-BatteryManager.onBatteryAlertDelay - 1)
        manager.refreshBatteryInfo()
        // Screen off, but not for long enough yet.
        #expect(manager.displaysOffOnBatterySince != nil)
        #expect(notifier.count(containing: "Orca") == 0)

        manager.displaysOffOnBatterySince = Date().addingTimeInterval(-BatteryManager.sleepBlockerAlertDelay - 1)
        for _ in 0..<20 { manager.refreshBatteryInfo() }
        #expect(notifier.count(containing: "Orca") == 1)

        // Waking the screen ends the episode.
        asleep = false
        manager.refreshBatteryInfo()
        #expect(!manager.hasAlertedSleepBlocker)
        #expect(manager.displaysOffOnBatterySince == nil)

        // Screen off long enough but nobody blocks sleep: no alert.
        asleep = true
        blockers.blockers = []
        manager.refreshBatteryInfo()
        manager.displaysOffOnBatterySince = Date().addingTimeInterval(-BatteryManager.sleepBlockerAlertDelay - 1)
        manager.refreshBatteryInfo()
        #expect(notifier.count(containing: "awake") == 1)
    }

    @Test func externalDisplayAlertFiresOncePerBatteryEpisode() {
        let notifier = RecordingNotifier()
        let previous = Notifier.sender
        Notifier.sender = notifier
        defer { Notifier.sender = previous }

        var s = snapshot(level: 70, plugged: false)
        s.isAdapterPhysicallyConnected = false
        let reader = FakeBatteryReader(.snapshot(s))
        let manager = BatteryManager(services: .fake(reader: reader))
        manager.isSmartAlertsEnabled = true
        var display = ExternalDisplayState(online: [2], awake: [2])
        manager.externalDisplayProbe = { display }

        // A long night on battery: many battery updates, one notification.
        manager.refreshBatteryInfo()
        manager.onBatterySince = Date().addingTimeInterval(-BatteryManager.onBatteryAlertDelay - 1)
        for _ in 0..<50 { manager.refreshBatteryInfo() }
        #expect(notifier.externalDisplayAlerts() == 1)

        // The display sleeping and waking again is still the same episode.
        display = ExternalDisplayState(online: [2], awake: [])
        manager.refreshBatteryInfo()
        display = ExternalDisplayState(online: [2], awake: [2])
        manager.refreshBatteryInfo()
        #expect(notifier.externalDisplayAlerts() == 1)

        // Plugging in ends the episode; a new one alerts again.
        reader.result = .snapshot(snapshot(level: 70, plugged: true))
        manager.refreshBatteryInfo()
        #expect(!manager.hasAlertedExternalDisplay)
        reader.result = .snapshot(s)
        manager.refreshBatteryInfo()
        manager.onBatterySince = Date().addingTimeInterval(-BatteryManager.onBatteryAlertDelay - 1)
        manager.refreshBatteryInfo()
        manager.refreshBatteryInfo()
        #expect(notifier.externalDisplayAlerts() == 2)

        // Unplugging the display ends the episode too.
        display = ExternalDisplayState()
        manager.refreshBatteryInfo()
        #expect(!manager.hasAlertedExternalDisplay)

        // Attached but asleep from the start: held back, no alert.
        display = ExternalDisplayState(online: [2], awake: [])
        for _ in 0..<5 { manager.refreshBatteryInfo() }
        #expect(notifier.externalDisplayAlerts() == 2)
    }

    @Test func externalDisplayAlertWaitsForAWakeToSettle() {
        let notifier = RecordingNotifier()
        let previous = Notifier.sender
        Notifier.sender = notifier
        defer { Notifier.sender = previous }

        var s = snapshot(level: 70, plugged: false)
        s.isAdapterPhysicallyConnected = false
        let manager = BatteryManager(services: .fake(reader: FakeBatteryReader(.snapshot(s))))
        manager.isSmartAlertsEnabled = true
        manager.externalDisplayProbe = { ExternalDisplayState(online: [4], awake: [4]) }
        let note = Notification(name: Notification.Name("test"))
        func settle() { manager.onBatterySince = Date().addingTimeInterval(-BatteryManager.onBatteryAlertDelay - 1) }

        // Battery events during a Dark Wake: no alert, however long the Mac has been on battery.
        manager.refreshBatteryInfo()
        manager.handleWillSleep(note)
        settle()
        manager.refreshBatteryInfo()
        #expect(notifier.externalDisplayAlerts() == 0)

        // Right after the wake the delay starts over; the time asleep does not count.
        manager.handleDidWake(note)
        manager.refreshBatteryInfo()
        #expect(notifier.externalDisplayAlerts() == 0)
        settle()
        manager.refreshBatteryInfo()
        #expect(notifier.externalDisplayAlerts() == 1)

        // Another sleep on the same battery run is still the same episode: no second alert.
        manager.handleWillSleep(note)
        manager.handleDidWake(note)
        manager.refreshBatteryInfo()
        settle()
        manager.refreshBatteryInfo()
        #expect(notifier.externalDisplayAlerts() == 1)
    }

    @Test func lowBatteryAlertIgnoresAClearedFlagWhileTheAdapterIsStillAttached() {
        let notifier = RecordingNotifier()
        let previous = Notifier.sender
        Notifier.sender = notifier
        defer { Notifier.sender = previous }

        // ExternalConnected lags behind an SMC adapter restore while the cable is still in.
        var s = snapshot(level: 8, plugged: false)
        s.isAdapterPhysicallyConnected = true
        let reader = FakeBatteryReader(.snapshot(s))
        let manager = BatteryManager(services: .fake(reader: reader))
        manager.isSmartAlertsEnabled = true
        manager.refreshBatteryInfo()
        manager.onBatterySince = Date().addingTimeInterval(-3600)
        manager.refreshBatteryInfo()
        #expect(manager.onBatterySince == nil)
        #expect(notifier.lowBatteryAlerts() == 0)

        // Really on battery: the first reading only starts the settle delay.
        s.isAdapterPhysicallyConnected = false
        reader.result = .snapshot(s)
        manager.refreshBatteryInfo()
        #expect(manager.onBatterySince != nil)
        #expect(notifier.lowBatteryAlerts() == 0)

        manager.onBatterySince = Date().addingTimeInterval(-BatteryManager.onBatteryAlertDelay - 1)
        manager.refreshBatteryInfo()
        #expect(notifier.lowBatteryAlerts() == 1)
    }

    @Test func lockingChargeSendsOneValidatedHelperCommand() async {
        let helper = FakeHelperGateway()
        let manager = BatteryManager(services: .fake(
            reader: FakeBatteryReader(.snapshot(snapshot(level: 80, charging: true))), helper: helper))
        manager.refreshBatteryInfo()
        manager.isHelperInstalled = true
        manager.chargeLimit = 80
        manager.setChargingInhibited(true, forceImmediate: true)
        let want = HelperCommand.chargeOff(ChargeLimit(clamping: 80))
        let sent = await waitUntil { helper.commands.contains(want) }
        #expect(sent)
    }

    @Test func withoutHelperNothingIsWritten() async {
        let helper = FakeHelperGateway(isBinaryPresent: false)
        let manager = BatteryManager(services: .fake(
            reader: FakeBatteryReader(.snapshot(snapshot(level: 80, charging: true))), helper: helper))
        manager.refreshBatteryInfo()
        manager.isHelperInstalled = false
        manager.chargeLimit = 80
        manager.setChargingInhibited(true, forceImmediate: true)
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(helper.commands.isEmpty)
    }

    @Test func helperStatusUsesVersionFromHelper() async {
        let helper = FakeHelperGateway()
        let manager = BatteryManager(services: .fake(helper: helper))
        var ready: Bool?
        manager.checkHelperStatus { ready = $0 }
        let done = await waitUntil { ready != nil }
        #expect(done)
        #expect(ready == true)
        #expect(manager.isHelperInstalled)
        #expect(helper.commands.contains(.version))
    }

    @Test func wrongHelperVersionMeansNotReady() async {
        let helper = FakeHelperGateway(reply: { _ in ("HELPER_VERSION:99", 0) })
        let manager = BatteryManager(services: .fake(helper: helper))
        var ready: Bool?
        manager.checkHelperStatus { ready = $0 }
        _ = await waitUntil { ready != nil }
        #expect(ready == false)
        #expect(!manager.isHelperInstalled)
    }

    @Test func missingHelperFileSkipsTheProbe() {
        let helper = FakeHelperGateway(isBinaryPresent: false)
        let manager = BatteryManager(services: .fake(helper: helper))
        var ready: Bool?
        manager.checkHelperStatus { ready = $0 }
        #expect(ready == false)
        #expect(helper.commands.isEmpty)
    }
}
extension BatteryManagerTests {
    @Test func chargeBandUsesBothThresholdsAndDoesNotOscillate() async {
        guard BatteryManager.supportsSystemChargeLimit else { return }
        let smc = FakeSMC(["CHIE": [0]])
        let helper = FakeHelperGateway { command in
            if command == .version { return ("HELPER_VERSION:\(PrivilegedHelper.requiredVersion)", 0) }
            if command == .dischargeOn { smc.set("CHIE", [8]) }
            if command == .dischargeOff { smc.set("CHIE", [0]) }
            return ("OK", 0)
        }
        let ceiling = FakeChargeCeiling()
        ceiling.isSupported = true
        _ = ceiling.setLimit(80)
        let reader = FakeBatteryReader(.snapshot(snapshot(level: 61)))
        let manager = BatteryManager(services: .fake(reader: reader, smc: smc, helper: helper, ceiling: { ceiling }))
        defer { manager.setLowChargeHold(false) }
        let ready = await waitUntil { manager.isHelperInstalled }
        guard ready else { Issue.record("Fake helper did not become ready"); return }

        for target in [50, 55, 65, 70, 60] {
            manager.setLowChargeTarget(target)
            #expect(manager.lowChargeBand == (target - 2)...(target + 2))
        }
        manager.setLowChargeTarget(56)
        #expect(manager.lowChargeTarget == 60)
        manager.setLowChargeHold(true)
        #expect(!manager.isAdjustingChargeLimit)
        #expect(!helper.commands.contains(.dischargeOn))

        func sample(_ level: Int, pluggedIn: Bool, cableDetected: Bool = true) {
            var reading = snapshot(level: level, plugged: pluggedIn, charging: pluggedIn)
            reading.isAdapterPhysicallyConnected = pluggedIn
            reading.adapterWatts = cableDetected ? 65 : nil
            reader.result = .snapshot(reading)
            manager.refreshBatteryInfo()
            manager.evaluatePowerManagement()
        }
        sample(62, pluggedIn: true)
        let disconnected = await waitUntil { smc.readKeyBytes("CHIE") == [8] }
        #expect(disconnected)
        sample(59, pluggedIn: false)
        #expect(manager.isPowerCableConnected)
        #expect(!helper.commands.contains(.dischargeOff))

        sample(58, pluggedIn: false)
        let restored = await waitUntil { !manager.isAdjustingChargeLimit && helper.commands.contains(.dischargeOff) }
        #expect(restored)

        sample(61, pluggedIn: true)
        #expect(helper.commands.filter { $0 == .dischargeOn }.count == 1)
        sample(62, pluggedIn: true)
        let restarted = await waitUntil { helper.commands.filter { $0 == .dischargeOn }.count == 2 }
        #expect(restarted)
        sample(61, pluggedIn: false, cableDetected: false)
        let unplugged = await waitUntil { !manager.isAdjustingChargeLimit }
        #expect(unplugged)
        #expect(helper.commands.filter { $0 == .dischargeOff }.count == 2)
        #expect(ceiling.limits == [80])
    }

    @Test func chargeBandStopsRetryingWhenAdapterSwitchDoesNotHold() async {
        guard BatteryManager.supportsSystemChargeLimit else { return }
        let smc = FakeSMC(["CHIE": [0]])
        let helper = FakeHelperGateway()
        let ceiling = FakeChargeCeiling()
        ceiling.isSupported = true
        let reader = FakeBatteryReader(.snapshot(snapshot(level: 76)))
        let manager = BatteryManager(services: .fake(reader: reader, smc: smc, helper: helper, ceiling: { ceiling }))
        defer { manager.setLowChargeHold(false) }
        let ready = await waitUntil { manager.isHelperInstalled }
        guard ready else { Issue.record("Fake helper did not become ready"); return }

        manager.setLowChargeTarget(70)
        manager.setLowChargeHold(true)
        let paused = await waitUntil { helper.commands.contains(.dischargeOff) && !manager.isAdjustingChargeLimit }
        #expect(paused)
        manager.evaluatePowerManagement()
        #expect(helper.commands.filter { $0 == .dischargeOn }.count == 1)
        #expect(manager.statusMessage == tr("\(70) % hold paused. macOS is managing charging."))
    }

    @Test func systemChargeLimitReadsAndWritesTheSameSetting() throws {
        guard BatteryManager.supportsSystemChargeLimit else { return }
        let ceiling = FakeChargeCeiling()
        ceiling.isSupported = true
        try #require(ceiling.setLimit(85))
        let helper = FakeHelperGateway(isBinaryPresent: false)
        let manager = BatteryManager(services: .fake(reader: FakeBatteryReader(.snapshot(snapshot(level: 80))),
                                                     helper: helper, ceiling: { ceiling }))
        #expect(manager.systemChargeLimit == 85)

        manager.setSystemChargeLimit(90)
        #expect(ceiling.currentLimit() == 90)
        #expect(manager.systemChargeLimit == 90)
        #expect(!manager.systemChargeLimitChangeFailed)

        try #require(ceiling.setLimit(95))
        manager.evaluatePowerManagement()
        #expect(manager.systemChargeLimit == 95)
        manager.setSystemChargeLimit(70)
        #expect(ceiling.limits == [85, 90, 95])
        ceiling.acceptsChanges = false
        manager.setSystemChargeLimit(80)
        #expect(manager.systemChargeLimit == 95)
        #expect(manager.systemChargeLimitChangeFailed)
        #expect(helper.commands.isEmpty)
    }

    @Test func nativeCalibrationOnlyRaisesTheLimitAfterDischargeAndRestoresIt() throws {
        guard BatteryManager.supportsSystemChargeLimit else { return }
        let ceiling = FakeChargeCeiling()
        ceiling.isSupported = true
        try #require(ceiling.setLimit(80))
        let helper = FakeHelperGateway(isBinaryPresent: false)
        let reader = FakeBatteryReader(.snapshot(snapshot(level: 75)))
        let manager = BatteryManager(services: .fake(reader: reader, helper: helper, ceiling: { ceiling }))
        defer {
            ceiling.acceptsChanges = true
            manager.cancelCalibration()
        }

        manager.startCalibration()
        #expect(manager.calibrationState == .discharging)
        #expect(ceiling.limits == [80])
        reader.result = .snapshot(snapshot(level: 20, plugged: false))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(ceiling.limits == [80])

        reader.result = .snapshot(snapshot(level: 20))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(manager.calibrationState == .charging)
        #expect(ceiling.limits == [80, 100])
        manager.setSystemChargeLimit(85)
        #expect(ceiling.currentLimit() == 100)

        reader.result = .snapshot(snapshot(level: 100, charging: true))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(manager.calibrationState == .charging)
        // A one-second unplug while macOS tops off must not leave the "plug in" message behind.
        reader.result = .snapshot(snapshot(level: 100, plugged: false))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(manager.calibrationMessage == "Plug in the charger to continue calibration.")
        reader.result = .snapshot(snapshot(level: 100, charging: true))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(manager.calibrationState == .charging)
        #expect(manager.calibrationMessage == "Step 2/3: Finishing the charge at 100%...")
        var full = snapshot(level: 100)
        full.isFullyCharged = true
        reader.result = .snapshot(full)
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(manager.calibrationState == .resting)
        reader.result = .snapshot(snapshot(level: 99, plugged: false))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(manager.calibrationState == .charging)

        ceiling.acceptsChanges = false
        manager.cancelCalibration()
        #expect(manager.calibrationError != nil)
        #expect(ceiling.currentLimit() == 100)
        ceiling.acceptsChanges = true
        manager.releaseAdapterOnLaunch()
        #expect(ceiling.limits == [80, 100, 80])
        #expect(manager.calibrationError == nil)
        #expect(helper.commands.isEmpty)
    }

    private func resetReturnState() {
        for key in ["battery_auto_return_after_gauge_charge", "battery_pending_gauge_return_limit",
                    "battery_return_after_calibration", "battery_calibration_previous_system_limit"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// A calibration ends at 100 %: with the helper and CHIE, LeanMac discharges once to the macOS limit,
    /// even with "Return to limit after full charge" off.
    private func calibratedManager(helper: FakeHelperGateway, smc: FakeSMC, reader: FakeBatteryReader) async throws -> BatteryManager? {
        let ceiling = FakeChargeCeiling()
        ceiling.isSupported = true
        try #require(ceiling.setLimit(80))
        let manager = BatteryManager(services: .fake(reader: reader, smc: smc, helper: helper, ceiling: { ceiling }))
        guard await waitUntil(3, { manager.isHelperInstalled }) else { Issue.record("Fake helper did not become ready"); return nil }
        manager.autoReturnAfterGaugeCharge = false
        manager.refreshBatteryInfo()
        manager.calibrationState = .resting
        manager.completeCalibration()
        #expect(manager.calibrationState == .completed)
        #expect(manager.returnsAfterCalibration)
        manager.calibrationState = .idle
        return manager
    }

    @Test func finishedCalibrationDischargesToTheMacOSLimit() async throws {
        guard BatteryManager.supportsSystemChargeLimit else { return }
        resetReturnState()
        defer { resetReturnState() }
        var full = snapshot(level: 100)
        full.isFullyCharged = true
        let helper = FakeHelperGateway()
        let smc = FakeSMC(["CHIE": [0]])
        let reader = FakeBatteryReader(.snapshot(full))
        guard let manager = try await calibratedManager(helper: helper, smc: smc, reader: reader) else { return }

        manager.evaluatePowerManagement()
        #expect(await waitUntil { helper.commands.contains(.dischargeOn) })
        smc.set("CHIE", [8])
        reader.result = .snapshot(snapshot(level: 80))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(await waitUntil { helper.commands.contains(.dischargeOff) })
        #expect(!manager.returnsAfterCalibration)
        #expect(!manager.autoReturnAfterGaugeCharge)
    }

    @Test func unpluggingAfterCalibrationCancelsTheReturn() async throws {
        guard BatteryManager.supportsSystemChargeLimit else { return }
        resetReturnState()
        defer { resetReturnState() }
        var full = snapshot(level: 100)
        full.isFullyCharged = true
        let helper = FakeHelperGateway()
        let reader = FakeBatteryReader(.snapshot(full))
        guard let manager = try await calibratedManager(helper: helper, smc: FakeSMC(["CHIE": [0]]), reader: reader) else { return }

        reader.result = .snapshot(snapshot(level: 99, plugged: false))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(!manager.returnsAfterCalibration)
        // A later full charge with the option off must not discharge.
        reader.result = .snapshot(full)
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(!helper.commands.contains(.dischargeOn))
    }

    @Test func lowerLimitDischargesUntilTarget() async {
        await verifyLowerLimitDischarge(unplugged: false)
    }

    @Test func unpluggingAdapterStopsLimitDischarge() async {
        await verifyLowerLimitDischarge(unplugged: true)
    }

    private func verifyLowerLimitDischarge(unplugged: Bool) async {
        let helper = FakeHelperGateway()
        let smc = FakeSMC(["CHLT": [80, 5, 5]])
        let reader = FakeBatteryReader(.snapshot(snapshot(level: 80, plugged: false)))
        let manager = BatteryManager(services: .fake(reader: reader, smc: smc, helper: helper))
        let ready = await waitUntil { manager.isHelperInstalled }
        guard ready else { Issue.record("Fake helper did not become ready"); return }
        manager.isTopUpActive = false
        manager.chargeLimit = 80
        manager.isProtectionEnabled = true
        reader.result = .snapshot(snapshot(level: 80))
        manager.refreshBatteryInfo()
        manager.chargeLimit = 70
        let started = await waitUntil { helper.commands.contains(.dischargeOn) }
        #expect(started)

        var duringDischarge = snapshot(level: 75, plugged: false)
        duringDischarge.isAdapterPhysicallyConnected = false
        duringDischarge.adapterWatts = 65
        reader.result = .snapshot(duringDischarge)
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(manager.isAdjustingChargeLimit)
        #expect(manager.isPowerCableConnected)
        #expect(!helper.commands.contains(.dischargeOff))

        var stopReading = snapshot(level: unplugged ? 75 : 70, plugged: false)
        stopReading.isAdapterPhysicallyConnected = false
        stopReading.adapterWatts = unplugged ? nil : 65
        reader.result = .snapshot(stopReading)
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        let restored = await waitUntil { helper.commands.contains(.dischargeOff) }
        #expect(restored)
        let finished = await waitUntil { !manager.isAdjustingChargeLimit }
        #expect(finished)
    }

    @Test func adapterFallbackDoesNotStartAnotherCycleAfterReachingTheLimit() async {
        let helper = FakeHelperGateway()
        let smc = FakeSMC(["CHLT": [80, 5, 5]])
        let reader = FakeBatteryReader(.snapshot(snapshot(level: 70)))
        let manager = BatteryManager(services: .fake(reader: reader, smc: smc, helper: helper))
        let ready = await waitUntil { manager.isHelperInstalled }
        guard ready else { Issue.record("Fake helper did not become ready"); return }
        manager.isTopUpActive = false
        manager.chargeLimit = 80
        manager.isProtectionEnabled = true
        manager.chargeLimit = 70

        reader.result = .snapshot(snapshot(level: 80, charging: true))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(!manager.isAdjustingChargeLimit)
        #expect(!helper.commands.contains(.dischargeOn))
    }

    @Test func cancelRestoresAdapterWhenDischargeCommandIsInFlight() async {
        let finishDischarge = DispatchSemaphore(value: 0)
        let helper = FakeHelperGateway(reply: { command in
            if command == .dischargeOn {
                guard finishDischarge.wait(timeout: .now() + 5) == .success else { return ("fixture timed out", 1) }
            }
            return command == .version ? ("HELPER_VERSION:\(PrivilegedHelper.requiredVersion)", 0) : ("OK", 0)
        })
        let manager = BatteryManager(services: .fake(
            reader: FakeBatteryReader(.snapshot(snapshot(level: 65))), helper: helper))
        let ready = await waitUntil { manager.isHelperInstalled }
        guard ready else { Issue.record("Fake helper did not become ready"); return }
        manager.calibrationState = .discharging
        manager.evaluatePowerManagement()
        let dischargeStarted = await waitUntil { helper.commands.contains(.dischargeOn) }
        guard dischargeStarted else { Issue.record("Fixture did not reach discharge command"); return }
        manager.cancelCalibration()
        finishDischarge.signal()
        #expect(manager.calibrationState == .idle)
        let restored = await waitUntil(1) { helper.commands.contains(.dischargeOff) }
        #expect(restored, "Successful in-flight discharge must be undone after cancellation")
    }
}
