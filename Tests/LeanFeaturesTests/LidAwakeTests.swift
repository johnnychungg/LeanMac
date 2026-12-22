// SPDX-License-Identifier: GPL-3.0-only
import Testing
import Foundation
import LeanDomain
import LeanTestSupport
@testable import LeanFeatures

/// The lid-closed awake mode follows the preference, the power source and the battery floor through the helper.
@MainActor
@Suite("Lid awake", .serialized)
struct LidAwakeTests {
    private func snapshot(level: Int, plugged: Bool) -> BatterySnapshot {
        var s = BatterySnapshot()
        s.currentCapacity = level
        s.maxCapacity = 100
        s.designCapacity = 5000
        s.nominalChargeCapacity = 4500
        s.isExternalConnected = plugged
        s.voltage = 12.0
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

    private func makeManager(level: Int, plugged: Bool, helper: FakeHelperGateway) -> (BatteryManager, FakeBatteryReader) {
        UserDefaults.standard.removeObject(forKey: "lid_awake_enabled")
        UserDefaults.standard.removeObject(forKey: "lid_awake_ac_only")
        let reader = FakeBatteryReader(.snapshot(snapshot(level: level, plugged: plugged)))
        let manager = BatteryManager(services: .fake(reader: reader, helper: helper))
        manager.lidPowerLossGrace = 0.1
        manager.refreshBatteryInfo()
        manager.isHelperInstalled = true
        return (manager, reader)
    }

    private func cleanUp() {
        UserDefaults.standard.removeObject(forKey: "lid_awake_enabled")
        UserDefaults.standard.removeObject(forKey: "lid_awake_ac_only")
    }

    @Test func turningOnSendsAdapterOnlyModeByDefault() async {
        defer { cleanUp() }
        let helper = FakeHelperGateway()
        let (manager, _) = makeManager(level: 60, plugged: true, helper: helper)
        manager.setLidAwake(true)
        #expect(await waitUntil { manager.isLidAwakeActive })
        #expect(helper.commands.contains(.lidAwakeOn(acOnly: true)))
    }

    @Test func adapterOnlyModeWaitsForPowerAndStopsOnBattery() async {
        defer { cleanUp() }
        let helper = FakeHelperGateway()
        let (manager, reader) = makeManager(level: 60, plugged: false, helper: helper)
        manager.setLidAwake(true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(!manager.isLidAwakeActive)
        #expect(!helper.commands.contains(.lidAwakeOn(acOnly: true)))

        reader.result = .snapshot(snapshot(level: 60, plugged: true))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(await waitUntil { manager.isLidAwakeActive })

        reader.result = .snapshot(snapshot(level: 60, plugged: false))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(await waitUntil { !manager.isLidAwakeActive })
        #expect(helper.commands.last == .lidAwakeOff)
    }

    /// A dock losing contact for a second must not end the mode: with the lid closed that puts the Mac to sleep.
    @Test func aShortPowerLossKeepsTheMode() async {
        defer { cleanUp() }
        let helper = FakeHelperGateway()
        let (manager, reader) = makeManager(level: 60, plugged: true, helper: helper)
        manager.lidPowerLossGrace = 30
        manager.setLidAwake(true)
        #expect(await waitUntil { manager.isLidAwakeActive })
        // Start-up commands (version, charge-on) may still arrive, so only the lid commands are counted.
        func lidCommands() -> [HelperCommand] {
            helper.commands.filter { $0 == .lidAwakeOff || $0 == .lidAwakeOn(acOnly: true) }
        }

        reader.result = .snapshot(snapshot(level: 60, plugged: false))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        manager.evaluatePowerManagement()
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(manager.isLidAwakeActive)
        #expect(lidCommands() == [.lidAwakeOn(acOnly: true)])

        // Back on power: confirmed once with the helper, whose watchdog may have ended the mode meanwhile.
        reader.result = .snapshot(snapshot(level: 60, plugged: true))
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(await waitUntil { lidCommands().count > 1 })
        try? await Task.sleep(nanoseconds: 200_000_000)
        manager.evaluatePowerManagement()
        #expect(lidCommands() == [.lidAwakeOn(acOnly: true), .lidAwakeOn(acOnly: true)])
        #expect(manager.isLidAwakeActive)
    }

    /// The grace period only covers a lost adapter, not the battery floor or the user's own switch.
    @Test func theFloorAndTheSwitchEndTheModeDuringTheGracePeriod() async {
        defer { cleanUp() }
        for useSwitch in [true, false] {
            let helper = FakeHelperGateway()
            let (manager, reader) = makeManager(level: 60, plugged: true, helper: helper)
            manager.lidPowerLossGrace = 30
            manager.setLidAwake(true)
            #expect(await waitUntil { manager.isLidAwakeActive })
            reader.result = .snapshot(snapshot(level: 60, plugged: false))
            manager.refreshBatteryInfo()
            manager.evaluatePowerManagement()
            #expect(manager.isLidAwakeActive)
            if useSwitch {
                manager.setLidAwake(false)
            } else {
                reader.result = .snapshot(snapshot(level: BatteryManager.lidAwakeBatteryFloor, plugged: false))
                manager.refreshBatteryInfo()
                manager.evaluatePowerManagement()
            }
            #expect(await waitUntil { !manager.isLidAwakeActive })
            #expect(helper.commands.contains(.lidAwakeOff))
        }
    }

    @Test func neverStartsAtOrBelowTheBatteryFloor() async {
        defer { cleanUp() }
        let helper = FakeHelperGateway()
        let (manager, _) = makeManager(level: BatteryManager.lidAwakeBatteryFloor, plugged: true, helper: helper)
        manager.lidAwakeOnlyOnAdapter = false
        manager.setLidAwake(true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(!manager.isLidAwakeActive)
        #expect(!helper.commands.contains { if case .lidAwakeOn = $0 { return true } else { return false } })
    }

    @Test func refusalIsNotRetriedInALoop() async {
        defer { cleanUp() }
        let helper = FakeHelperGateway(reply: { command in
            if case .lidAwakeOn = command { return ("ERROR: battery below floor", 3) }
            return command == .version ? ("HELPER_VERSION:\(PrivilegedHelper.requiredVersion)", 0) : ("OK", 0)
        })
        let (manager, _) = makeManager(level: 60, plugged: true, helper: helper)
        manager.setLidAwake(true)
        #expect(await waitUntil { manager.lidAwakeFailed })
        manager.evaluatePowerManagement()
        manager.evaluatePowerManagement()
        try? await Task.sleep(nanoseconds: 200_000_000)
        let attempts = helper.commands.filter { if case .lidAwakeOn = $0 { return true } else { return false } }.count
        #expect(attempts == 1)
        #expect(!manager.isLidAwakeActive)
    }

    /// Unplugging during a LeanMac discharge: the adapter must be restored before the lid mode is turned off,
    /// otherwise the helper sees the adapter still cut and skips putting a closed-lid Mac to sleep.
    @Test func unpluggingDuringADischargeRestoresTheAdapterBeforeEndingTheLidMode() async {
        defer { cleanUp() }
        let helper = FakeHelperGateway()
        let smc = FakeSMC(["CHLT": [80, 5, 5]])
        let reader = FakeBatteryReader(.snapshot(snapshot(level: 80, plugged: false)))
        UserDefaults.standard.removeObject(forKey: "lid_awake_enabled")
        UserDefaults.standard.removeObject(forKey: "lid_awake_ac_only")
        let manager = BatteryManager(services: .fake(reader: reader, smc: smc, helper: helper))
        manager.lidPowerLossGrace = 0.1
        #expect(await waitUntil { manager.isHelperInstalled })
        manager.isTopUpActive = false
        manager.chargeLimit = 80
        manager.isProtectionEnabled = true
        reader.result = .snapshot(snapshot(level: 80, plugged: true))
        manager.refreshBatteryInfo()
        manager.setLidAwake(true)
        #expect(await waitUntil { manager.isLidAwakeActive })
        manager.chargeLimit = 70
        #expect(await waitUntil { helper.commands.contains(.dischargeOn) })

        var unplugged = snapshot(level: 75, plugged: false)
        unplugged.isAdapterPhysicallyConnected = false
        reader.result = .snapshot(unplugged)
        manager.refreshBatteryInfo()
        manager.evaluatePowerManagement()
        #expect(await waitUntil { !manager.isLidAwakeActive })
        let restore = helper.commands.lastIndex(of: .dischargeOff)
        let lidOff = helper.commands.lastIndex(of: .lidAwakeOff)
        #expect(restore != nil && lidOff != nil && restore! < lidOff!)
    }

    @Test func turningOffRestoresSleep() async {
        defer { cleanUp() }
        let helper = FakeHelperGateway()
        let (manager, _) = makeManager(level: 60, plugged: true, helper: helper)
        manager.setLidAwake(true)
        #expect(await waitUntil { manager.isLidAwakeActive })
        manager.setLidAwake(false)
        #expect(await waitUntil { !manager.isLidAwakeActive })
        #expect(helper.commands.last == .lidAwakeOff)
    }

    /// The uninstall turns the lid mode off and deletes the sudoers rule itself; afterwards the app must not call the
    /// removed helper again (that call needs a password and only logs a failure).
    @Test func removingTheHelperSendsNothingAfterUninstall() async {
        defer { cleanUp() }
        let helper = FakeHelperGateway()
        UserDefaults.standard.removeObject(forKey: "lid_awake_enabled")
        UserDefaults.standard.removeObject(forKey: "lid_awake_ac_only")
        let reader = FakeBatteryReader(.snapshot(snapshot(level: 60, plugged: true)))
        let manager = BatteryManager(services: .fake(reader: reader, helper: helper,
                                                     installer: FakeHelperInstaller(uninstallSucceeds: true)))
        manager.refreshBatteryInfo()
        manager.isHelperInstalled = true
        manager.setLidAwake(true)
        #expect(await waitUntil { manager.isLidAwakeActive })
        let before = helper.commands.count
        manager.removeHelper()
        #expect(await waitUntil { !manager.isHelperInstalled })
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(Array(helper.commands.dropFirst(before)).isEmpty)
        #expect(!manager.isLidAwakeEnabled)
        #expect(!manager.isLidAwakeActive)
    }

    @Test func withoutHelperItCannotBeEnabled() {
        defer { cleanUp() }
        let helper = FakeHelperGateway()
        let (manager, _) = makeManager(level: 60, plugged: true, helper: helper)
        manager.isHelperInstalled = false
        manager.setLidAwake(true)
        #expect(!manager.isLidAwakeEnabled)
    }
}
