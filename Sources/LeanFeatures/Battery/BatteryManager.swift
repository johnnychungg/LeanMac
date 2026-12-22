// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import LeanDomain
import Combine
import AppKit

// MARK: - Battery Manager (Hardware Care & Longevity)

@MainActor
public class BatteryManager: ObservableObject {
    public static let shared = BatteryManager(services: BatteryServices.current)

    // MARK: - Published State
    @Published public var hasBattery: Bool = true
    @Published public var currentLevel: Int = 100
    @Published public var maxCapacityPercent: Int = 100
    @Published public var nominalCapacity: Int = 0
    @Published public var designCapacity: Int = 0
    /// Capacity in mAh from the live readings and macOS's daily log; see `BatteryCapacity`.
    @Published public private(set) var capacity = BatteryCapacity()
    /// Health in percent of the design capacity, from the daily log or, until that is read, a live reading.
    @Published public var healthPercent: Int = 100
    @Published public private(set) var isHealthEstimated = false
    @Published public var cycleCount: Int = 0
    @Published public private(set) var designCycleCount: Int = 0
    @Published public var temperature: Double = 0.0      // in °C
    public var hasIOKitTemperature: Bool = true
    @Published public var voltage: Double = 0.0          // in Volts
    @Published public var amperage: Int = 0              // in mA
    @Published public var wattage: Double = 0.0          // in Watts
    @Published public var isPluggedIn: Bool = false
    @Published public var isCharging: Bool = false
    @Published public var isFullyCharged: Bool = false
    @Published public var timeRemaining: Int = 0         // in minutes
    @Published public var isBypassActive: Bool = false    // SMC CHTE = 1 (Running direct from AC)
    @Published public var isHelperInstalled: Bool = false
    @Published public var helperVersion: Int = 0
    /// An older helper answers, but this app needs a newer one (the installed copy is replaced by Install).
    public var isHelperOutdated: Bool { helperVersion > 0 && helperVersion != PrivilegedHelper.requiredVersion }
    @Published public var isInstallingHelper: Bool = false
    @Published public private(set) var isRemovingHelper = false
    @Published public private(set) var helperRemovalFailed = false
    @Published public var statusMessage: String = tr("Checking...")
    @Published public var lastUpdated: Date = Date()
    @Published public private(set) var systemChargeLimit: Int?
    @Published public private(set) var systemChargeLimitChangeFailed = false
    static let systemChargeLimits = [80, 85, 90, 95, 100]
    public var followsSystemChargeLimit: Bool { Self.supportsSystemChargeLimit && ceiling.isSupported }
    static let lowChargeTargets = [50, 55, 60, 65, 70]
    @Published var autoReturnAfterGaugeCharge = UserDefaults.standard.bool(forKey: "battery_auto_return_after_gauge_charge") {
        didSet {
            UserDefaults.standard.set(autoReturnAfterGaugeCharge, forKey: "battery_auto_return_after_gauge_charge")
            if !autoReturnAfterGaugeCharge {
                // A return armed by a finished calibration does not depend on this option.
                if !isReturningAfterGaugeCharge && !returnsAfterCalibration {
                    UserDefaults.standard.removeObject(forKey: Self.pendingGaugeReturnLimitKey)
                }
                evaluatePowerManagement()
            }
        }
    }
    private static let pendingGaugeReturnLimitKey = "battery_pending_gauge_return_limit"
    private var pendingGaugeReturnLimit: Int? {
        let value = UserDefaults.standard.integer(forKey: Self.pendingGaugeReturnLimitKey)
        return Self.systemChargeLimits.contains(value) && value < 100 ? value : nil
    }
    private var isReturningAfterGaugeCharge = false
    /// Set with `pendingGaugeReturnLimitKey` when a calibration ends at 100%: discharge once to the macOS limit,
    /// even with "Return to limit after full charge" off. Invariant: this flag implies a pending return limit.
    private static let returnsAfterCalibrationKey = "battery_return_after_calibration"
    private(set) var returnsAfterCalibration: Bool {
        get { UserDefaults.standard.bool(forKey: Self.returnsAfterCalibrationKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.returnsAfterCalibrationKey) }
    }
    private var returnsToLimitAfterFullCharge: Bool { autoReturnAfterGaugeCharge || returnsAfterCalibration }
    private func clearPendingGaugeReturn() {
        UserDefaults.standard.removeObject(forKey: Self.pendingGaugeReturnLimitKey)
        returnsAfterCalibration = false
    }
    private static let lowChargeHoldKey = "battery_hold_around_70"
    private static let lowChargeTargetKey = "battery_low_charge_target"
    @Published private(set) var isLowChargeHoldEnabled = false
    @Published private(set) var lowChargeTarget = 70
    var lowChargeBand: ClosedRange<Int> { (lowChargeTarget - 2)...(lowChargeTarget + 2) }
    var supportsLowChargeHold: Bool { followsSystemChargeLimit && services.smc.readKeyBytes("CHIE")?.count == 1 }
    @Published public private(set) var chargeHistory: [BatteryHistoryEntry] = []
    private var lastChargeCommandFailed = false
    private let historyKey = "battery_charge_history_v1"

    public static var supportsSystemChargeLimit: Bool {
        if #available(macOS 26.4, *) {
            #if arch(arm64)
            return true
            #endif
        }
        return false
    }

    func setSystemChargeLimit(_ limit: Int) {
        guard followsSystemChargeLimit, !isCalibrating, Self.systemChargeLimits.contains(limit) else { return }
        let accepted = ceiling.setLimit(limit)
        refreshSystemChargeLimit()
        systemChargeLimitChangeFailed = !accepted || systemChargeLimit != limit
        if !systemChargeLimitChangeFailed {
            UserDefaults.standard.removeObject(forKey: Self.calibrationPreviousLimitKey)
            calibrationError = nil
        }
        recordChargeHistory()
    }

    private func refreshSystemChargeLimit() {
        let limit = ceiling.currentLimit()
        setIfChanged(&systemChargeLimit, Self.systemChargeLimits.contains(limit) ? limit : nil)
    }

    func setLowChargeHold(_ enabled: Bool) {
        guard !enabled || (supportsLowChargeHold && isHelperInstalled && !isRemovingHelper) else { return }
        guard isLowChargeHoldEnabled != enabled else { return }
        isLowChargeHoldEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.lowChargeHoldKey)
        if enabled { drainFailed = false }
        refreshBatteryInfo()
        evaluatePowerManagement()
        syncPollingTimer()
        updateAppNapProtection()
    }

    func setLowChargeTarget(_ target: Int) {
        guard Self.lowChargeTargets.contains(target), target != lowChargeTarget else { return }
        lowChargeTarget = target
        UserDefaults.standard.set(target, forKey: Self.lowChargeTargetKey)
        refreshBatteryInfo()
        evaluatePowerManagement()
        syncPollingTimer()
        updateAppNapProtection()
    }

    public func clearChargeHistory() {
        chargeHistory = []
        UserDefaults.standard.removeObject(forKey: historyKey)
    }

    private func recordChargeHistory(failed: Bool? = nil) {
        if let failed { lastChargeCommandFailed = failed }
        // Loading the preferences in `init` already evaluates power management. Without this check that recorded the
        // default state (100 %, unplugged) and overwrote the saved history before it was loaded.
        guard hasBattery, measuredChargeLevel != nil else { return }
        let status = BatteryHistoryEntry.Status(
            percent: currentLevel, limit: followsSystemChargeLimit
                ? systemChargeLimit.flatMap { $0 < 100 ? $0 : nil }
                : (isProtectionEnabled && !isTopUpActive ? chargeLimit : nil),
            pluggedIn: isPluggedIn, charging: isCharging, adapterWatts: adapterWatts, failed: lastChargeCommandFailed)
        let now = Date()
        let recent = BatteryHistoryEntry.retain(chargeHistory, now: now)
        let updated = recent.last?.status.hasSameChargeState(as: status) == true
            ? recent : BatteryHistoryEntry.retain(recent + [.init(date: now, status: status)], now: now)
        guard chargeHistory != updated else { return }
        chargeHistory = updated
        if let data = try? JSONEncoder().encode(chargeHistory) { UserDefaults.standard.set(data, forKey: historyKey) }
    }

    // Extended Telemetry
    @Published public var adapterWatts: Int = 0          // e.g. 30W
    @Published public var adapterDescription: String = "" // e.g. "pd charger"
    @Published public var adapterSerial: String = ""
    @Published public var batterySerial: String = ""
    @Published public var gasGaugeChip: String = ""

    // User Settings (Stored in UserDefaults)
    @Published public var isProtectionEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(isProtectionEnabled, forKey: "battery_protection_enabled")
            if isProtectionEnabled && !oldValue {
                drainFailed = false
                drainRequested = chargeLimit < 80
            }
            updateAppNapProtection()
            if !isProtectionEnabled {
                self.isBypassActive = false
                setChargingInhibited(false, forceImmediate: true)
            }
            evaluatePowerManagement()
            syncPollingTimer()
        }
    }

    @Published public var chargeLimit: Int = 80 {
        didSet {
            UserDefaults.standard.set(chargeLimit, forKey: "battery_charge_limit")
            lastAppliedLimit = 0 // Force immediate SMC re-apply on limit change
            if chargeLimit != oldValue {
                drainRequested = chargeLimit < oldValue
                drainFailed = false
                legacyLimitRejected = false
            }
            evaluatePowerManagement()
        }
    }

    @Published public var isTopUpActive: Bool = false {
        didSet {
            UserDefaults.standard.set(isTopUpActive, forKey: "battery_top_up_active")
            updateAppNapProtection()
            lastAppliedInhibitState = nil
            evaluatePowerManagement()
            syncPollingTimer()
        }
    }

    @Published public var isTempAlertEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isTempAlertEnabled, forKey: "battery_temp_alert_enabled")
        }
    }

    @Published public var isSmartAlertsEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isSmartAlertsEnabled, forKey: "battery_smart_alerts_enabled")
        }
    }

    // Hardware Tab Selection (0: Power & Battery, 1: Sleep Guard, 2: Calibration)
    @Published public var selectedHardwareTab: Int = 0

    // Sleep Guard Settings & State
    @Published public var isSleepGuardEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isSleepGuardEnabled, forKey: "battery_sleep_guard_enabled")
        }
    }

    @Published public var sleepGuardTurnOffBluetooth: Bool = true {
        didSet {
            UserDefaults.standard.set(sleepGuardTurnOffBluetooth, forKey: "battery_sleep_guard_bt")
        }
    }

    // Lid-closed awake mode (helper: pmset disablesleep). The preference is kept; the active state is what the helper did.
    @Published public private(set) var isLidAwakeEnabled = UserDefaults.standard.bool(forKey: "lid_awake_enabled")
    @Published public var lidAwakeOnlyOnAdapter: Bool = UserDefaults.standard.object(forKey: "lid_awake_ac_only") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(lidAwakeOnlyOnAdapter, forKey: "lid_awake_ac_only")
            // The helper stores the mode when it turns the mode on: switch off and back on with the new mode.
            if isLidAwakeActive { lidAwakeNeedsRestart = true }
            syncLidAwake()
        }
    }
    @Published public private(set) var isLidAwakeActive = false
    @Published public private(set) var lidAwakeFailed = false
    private var lidAwakeCommandInFlight = false
    private var lidAwakeNeedsRestart = false
    /// A dock or connector can lose contact for a few seconds, and IOKit lags behind an adapter restore. Ending the
    /// adapter-only mode with the lid closed puts the Mac to sleep, so the power must be gone for this long first.
    var lidPowerLossGrace: TimeInterval = 10
    private var lidPowerLostSince: Date?
    private var lidPowerLossCheck: DispatchWorkItem?
    /// At or under this level the helper refuses and undoes the mode (`BATTERY_FLOOR` in leanmac-power).
    static let lidAwakeBatteryFloor = 10

    /// What happened during the last sleep. Only numbers are stored; the sentence is built at display time so it
    /// always follows the current language (a stored sentence would stay in the language it was written in).
    public struct SleepRecord: Codable, Equatable, Sendable {
        public var seconds: Int
        public var from: Int
        public var to: Int
    }
    @Published public var lastSleepRecord: SleepRecord?

    public var lastSleepReport: String {
        guard let r = lastSleepRecord else { return "" }
        return Self.sleepSummary(r)
    }

    static func sleepSummary(_ r: SleepRecord) -> String {
        let hours = r.seconds / 3600
        let mins = (r.seconds % 3600) / 60
        return tr("Slept \(hours)h\(mins)m • \(sleepDrainText(from: r.from, to: r.to))")
    }

    static func sleepDrainText(from: Int, to: Int) -> String {
        let delta = to - from
        return delta >= 0 ? tr("Battery drain: 0%") : tr("Battery drain: \(abs(delta))% (\(from)% → \(to)%)")
    }

    private var sleepDate: Date? = nil
    private var sleepBatteryLevel: Int = 0
    /// Persisted in UserDefaults so that if the app dies while the Mac sleeps, Bluetooth is still turned back on at the next launch.
    private var wasBluetoothTurnedOffBySleepGuard: Bool {
        get { UserDefaults.standard.bool(forKey: "battery_bt_off_by_guard") }
        set { UserDefaults.standard.set(newValue, forKey: "battery_bt_off_by_guard") }
    }

    /// Turns Bluetooth back on if Sleep Guard itself turned it off. Safe to call repeatedly.
    public func restoreBluetoothIfNeeded() {
        guard wasBluetoothTurnedOffBySleepGuard else { return }
        if bluetooth.isAvailable {
            bluetooth.isPowerOn = true
        }
        wasBluetoothTurnedOffBySleepGuard = false
    }

    // Calibration State Machine
    public enum CalibrationState: String, CaseIterable {
        case idle = "idle"
        case discharging = "discharging"
        case charging = "charging"
        case resting = "resting"
        case completed = "completed"
    }

    @Published public var calibrationState: CalibrationState = .idle
    @Published public var calibrationMessage: String = ""
    @Published private(set) var calibrationError: String?
    private static let calibrationPreviousLimitKey = "battery_calibration_previous_system_limit"
    var isCalibrating: Bool { calibrationState != .idle && calibrationState != .completed }
    /// The adapter is cut through the SMC (CHIE) to discharge the battery while plugged in.
    private lazy var adapterController = BatteryAdapterController(helper: helper, queue: helperQueue)
    @Published private var isDrainingToChargeLimit = false
    @Published private var isRestoringChargeLimitAdapter = false
    public var isAdjustingChargeLimit: Bool { isDrainingToChargeLimit || isRestoringChargeLimitAdapter }
    private var drainRequested = false
    private var drainFailed = false
    private var legacyLimitRejected = false
    private var measuredChargeLevel: Int?
    private var isAdapterPhysicallyConnected: Bool?
    private var hasAdapterDetails = false
    public var isPowerCableConnected: Bool {
        isPluggedIn || ((isAdjustingChargeLimit || adapterDisabledByApp || adapterCommandInFlight) &&
            (isAdapterPhysicallyConnected == true || hasAdapterDetails))
    }

    private var firmwareChargeLimit: Int? {
        guard let raw = services.smc.readKeyBytes("CHLT"), raw.count == 3,
              (80...100).contains(raw[0]) else { return nil }
        return Int(raw[0])
    }

    private var usesAdapterForChargeLimit: Bool {
        guard chargeLimit < 80, isHelperInstalled, firmwareChargeLimit != nil else { return false }
        return readHardwareBypassInProcess() == nil || legacyLimitRejected
    }
    private var adapterDisabledByApp: Bool { adapterController.isDisconnected }
    private var adapterCommandInFlight: Bool { adapterController.isChanging }
    private var dischargeUnsupported = false
    private var restingTimer: Timer?

    // Auto-Scheduled Calibration
    @Published public var isAutoCalibrationEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(isAutoCalibrationEnabled, forKey: "battery_auto_calibration_enabled")
            syncPollingTimer()
        }
    }

    @Published public var calibrationIntervalDays: Int = 30 {
        didSet {
            UserDefaults.standard.set(calibrationIntervalDays, forKey: "battery_calibration_interval_days")
        }
    }

    @Published public var lastCalibrationDate: Date? = nil {
        didSet {
            if let date = lastCalibrationDate {
                UserDefaults.standard.set(date.timeIntervalSince1970, forKey: "battery_last_calibration_timestamp")
            }
        }
    }

    public var nextScheduledCalibrationDate: Date {
        let base = lastCalibrationDate ?? Date()
        return Calendar.current.date(byAdding: .day, value: calibrationIntervalDays, to: base) ?? Date()
    }

    public var daysRemainingUntilCalibration: Int {
        let now = Date()
        let next = nextScheduledCalibrationDate
        let diff = Calendar.current.dateComponents([.day], from: now, to: next).day ?? 0
        return max(0, diff)
    }

    public var tempAlertThreshold: Double = 38.0 // Warning at 38°C
    private var lastTempAlertDate: Date? = nil
    /// The external-display alert fires once per episode (on battery with an external display attached) and re-arms
    /// only when that episode ends (AC back or no external display), so a night on battery cannot turn into
    /// a notification every 15 minutes. A sleeping display only holds the alert back; it does not end the episode.
    private(set) var hasAlertedExternalDisplay = false
    /// Live external-display state. It reads WindowServer instead of `DisplayManager.monitors`, which can hold
    /// a snapshot taken mid-reconfiguration (a dock being unplugged) until the next display change.
    var externalDisplayProbe: () -> ExternalDisplayState = { DisplayManager.externalDisplayState() }
    /// "Another app keeps the Mac awake" alert: on battery with every display asleep for `sleepBlockerAlertDelay`
    /// while some app holds a sleep assertion. Once per episode; the episode ends when a display wakes, AC returns
    /// or the Mac sleeps.
    static let sleepBlockerAlertDelay: TimeInterval = 10 * 60
    var displaysAsleepProbe: () -> Bool = { DisplayManager.allDisplaysAsleep() }
    var displaysOffOnBatterySince: Date?
    private var displaysOffStartLevel: Int?
    private(set) var hasAlertedSleepBlocker = false
    private var sleepBlockerCheck: DispatchWorkItem?
    /// Sleep Guard reports are skipped for sleeps shorter than this (a lid closed and reopened right away).
    static let sleepReportMinimumSeconds = 5 * 60
    /// Last power state written to the log, so only transitions are logged.
    private var lastLoggedPowerState: String?
    private var lastWillSleepDate: Date?
    /// When the Mac was first seen running on battery with no adapter at all. Battery alerts wait for this state
    /// to settle, because IOKit's ExternalConnected lags a few seconds behind an SMC adapter restore.
    var onBatterySince: Date? = nil
    static let onBatteryAlertDelay: TimeInterval = 60
    private var lastLowBatteryAlertLevel: Int? = nil
    /// The "Charge locked" notice is informational, so it must not repeat on every app launch or battery wobble.
    /// The state survives restarts, and the notice is also rate-limited.
    private var hasAlertedBypassThisSession: Bool {
        get { UserDefaults.standard.bool(forKey: "battery_lock_notice_shown") }
        set { UserDefaults.standard.set(newValue, forKey: "battery_lock_notice_shown") }
    }
    private static let lockNoticeMinInterval: TimeInterval = 12 * 3600

    private var timer: Timer?
    private var timerInterval: TimeInterval = 0
    private var isPopoverVisible: Bool = false
    private let services: BatteryServices
    private nonisolated var helper: HelperGateway { services.helper }
    private let bluetooth: BluetoothControlling
    private let ceiling: ChargeCeilingControlling
    private let powerObserver: PowerSourceObserving
    private var appNapActivityToken: NSObjectProtocol?
    private var lastAppliedInhibitState: Bool? = nil
    private var lastAppliedLimit: Int = 0
    private var lastSMCWriteDate: Date = .distantPast
    private var consecutiveChargeSpikes: Int = 0

    package init(services: BatteryServices) {
        self.services = services
        self.bluetooth = services.bluetoothFactory()
        self.ceiling = services.ceilingFactory()
        self.powerObserver = services.powerSourceObserverFactory()
        // Load preferences
        if UserDefaults.standard.object(forKey: "battery_protection_enabled") != nil {
            self.isProtectionEnabled = UserDefaults.standard.bool(forKey: "battery_protection_enabled")
        } else {
            self.isProtectionEnabled = false
        }

        if UserDefaults.standard.object(forKey: "battery_temp_alert_enabled") != nil {
            self.isTempAlertEnabled = UserDefaults.standard.bool(forKey: "battery_temp_alert_enabled")
        } else {
            self.isTempAlertEnabled = true
        }

        if UserDefaults.standard.object(forKey: "battery_smart_alerts_enabled") != nil {
            self.isSmartAlertsEnabled = UserDefaults.standard.bool(forKey: "battery_smart_alerts_enabled")
        } else {
            self.isSmartAlertsEnabled = true
        }

        if UserDefaults.standard.object(forKey: "battery_sleep_guard_enabled") != nil {
            self.isSleepGuardEnabled = UserDefaults.standard.bool(forKey: "battery_sleep_guard_enabled")
        } else {
            self.isSleepGuardEnabled = true
        }

        if UserDefaults.standard.object(forKey: "battery_sleep_guard_bt") != nil {
            self.sleepGuardTurnOffBluetooth = UserDefaults.standard.bool(forKey: "battery_sleep_guard_bt")
        } else {
            self.sleepGuardTurnOffBluetooth = true
        }

        // The old key held a finished sentence in whatever language was active at the time; drop it.
        UserDefaults.standard.removeObject(forKey: "battery_last_sleep_report")
        self.lastSleepRecord = UserDefaults.standard.data(forKey: "battery_last_sleep_record")
            .flatMap { try? JSONDecoder().decode(SleepRecord.self, from: $0) }

        let savedLimit = UserDefaults.standard.integer(forKey: "battery_charge_limit")
        if savedLimit >= 50 && savedLimit <= 100 {
            self.chargeLimit = savedLimit
        } else {
            self.chargeLimit = 80
        }

        self.isTopUpActive = UserDefaults.standard.bool(forKey: "battery_top_up_active")
        isLowChargeHoldEnabled = UserDefaults.standard.bool(forKey: Self.lowChargeHoldKey)
        let savedLowTarget = UserDefaults.standard.integer(forKey: Self.lowChargeTargetKey)
        if Self.lowChargeTargets.contains(savedLowTarget) { lowChargeTarget = savedLowTarget }
        drainRequested = isProtectionEnabled && chargeLimit < 80 && !isTopUpActive
        isReturningAfterGaugeCharge = false
        chargeHistory = UserDefaults.standard.data(forKey: historyKey)
            .flatMap { try? JSONDecoder().decode([BatteryHistoryEntry].self, from: $0) }
            .map { BatteryHistoryEntry.retain($0, now: Date()) } ?? []

        // Off by default: automatic calibration manipulates charging/discharging and has little benefit on modern batteries.
        self.isAutoCalibrationEnabled = UserDefaults.standard.bool(forKey: "battery_auto_calibration_enabled")

        let savedInterval = UserDefaults.standard.integer(forKey: "battery_calibration_interval_days")
        if savedInterval >= 15 && savedInterval <= 120 {
            self.calibrationIntervalDays = savedInterval
        } else {
            self.calibrationIntervalDays = 30
        }

        let lastCalTimestamp = UserDefaults.standard.double(forKey: "battery_last_calibration_timestamp")
        if lastCalTimestamp > 0 {
            self.lastCalibrationDate = Date(timeIntervalSince1970: lastCalTimestamp)
        } else {
            let now = Date()
            self.lastCalibrationDate = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: "battery_last_calibration_timestamp")
        }

        // Setup Sleep & Real-Time IOPowerSources Observers
        setupSleepObservers()
        setupPowerSourceNotifications()
        updateAppNapProtection()

        // Initial check
        checkHelperStatus()
        refreshBatteryInfo()
        checkSMCBypassStatus()
        evaluatePowerManagement()
        checkAutoCalibrationSchedule()

        // Start background polling timer
        startPolling()
    }

    deinit {
        timer?.invalidate()
        restingTimer?.invalidate()
        if let token = appNapActivityToken {
            ProcessInfo.processInfo.endActivity(token)
        }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: - Real-Time Hardware Power Notifications & App Nap Prevention

    private func setupPowerSourceNotifications() {
        powerObserver.start { [weak self] in
            guard let self else { return }
            self.refreshBatteryInfo()
            self.checkSMCBypassStatus()
            self.evaluatePowerManagement()
            self.updateAppNapProtection()
            self.syncPollingTimer()
        }
    }

    /// System is asleep: stop timers and the App Nap token so Dark Wake / Power Nap are not prolonged by LeanMac.
    private var systemAsleep = false

    /// Every command to the privileged helper goes through this one serial queue so a charge-on can never
    /// overtake a charge-off. Work on it must never wait for the main thread (`queue.sync` is used from main).
    private let helperQueue = DispatchQueue(label: "com.local.leanmac.helper", qos: .utility)

    private func updateAppNapProtection() {
        // Keep monitoring awake during calibration, adapter transitions and active charge control.
        let needsActiveMonitoring = !systemAsleep && (isAdjustingChargeLimit || isCalibrating ||
            (isLowChargeHoldEnabled && followsSystemChargeLimit && isPluggedIn && isHelperInstalled && !drainFailed) ||
            (!followsSystemChargeLimit && isPluggedIn && ((isProtectionEnabled && !isBypassActive) || isTopUpActive)))
        if needsActiveMonitoring {
            if appNapActivityToken == nil {
                appNapActivityToken = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiatedAllowingIdleSystemSleep,
                    reason: "LeanMac Active Charging Limiter"
                )
            }
        } else if let token = appNapActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            appNapActivityToken = nil
        }
    }

    // MARK: - Sleep Guard Lifecycle

    private func setupSleepObservers() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWillSleep(_:)),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleDidWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleScreensDidSleep(_:)),
            name: NSWorkspace.screensDidSleepNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleScreensDidWake(_:)),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )
    }

    /// Starts the "screen off on battery" clock when the screens go dark, and checks again once the alert delay has
    /// passed: on battery with the popover closed there is no polling timer, only battery events every percent or so.
    @objc private func handleScreensDidSleep(_ notification: Notification) {
        guard !isPluggedIn, displaysOffOnBatterySince == nil else { return }
        displaysOffOnBatterySince = Date()
        displaysOffStartLevel = currentLevel
        sleepBlockerCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in self?.refreshBatteryInfo() }
        }
        sleepBlockerCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.sleepBlockerAlertDelay + 5, execute: work)
    }

    @objc private func handleScreensDidWake(_ notification: Notification) {
        resetSleepBlockerEpisode()
    }

    @objc func handleWillSleep(_ notification: Notification) {
        // 0. Stop all background activity while asleep (after the charge limit below has been written)
        defer {
            systemAsleep = true
            syncPollingTimer()
            updateAppNapProtection()
        }
        lastWillSleepDate = Date()
        resetSleepBlockerEpisode()
        appLog("😴 System will sleep. level=\(currentLevel)% power=\(isPluggedIn ? "AC" : "battery")")
        // 0b. Never sleep with the adapter cut by a calibration discharge; wake re-evaluates and re-engages it.
        if !isRemovingHelper { restoreAdapterBeforeSuspending() }
        // 1. Always enforce battery charge limit before sleep (even if Sleep Guard BT feature is off)
        if !isRemovingHelper && !followsSystemChargeLimit && isProtectionEnabled && !isTopUpActive && calibrationState == .idle,
           !usesAdapterForChargeLimit {
            if ceiling.isSupported && chargeLimit >= 80 {
                _ = ceiling.setLimit(chargeLimit)
            }
            if isHelperInstalled {
                if currentLevel >= chargeLimit {
                    _ = helperQueue.sync { helper.run(.chargeOff(ChargeLimit(clamping: chargeLimit))) }
                } else {
                    _ = helperQueue.sync { helper.run(.chargeOn(ChargeLimit(clamping: chargeLimit))) }
                }
            }
        }

        // 2. Sleep Guard Bluetooth & drain tracking
        guard isSleepGuardEnabled else { return }
        self.sleepDate = Date()
        self.sleepBatteryLevel = self.currentLevel

        // Turn off Bluetooth if configured to prevent phantom Dark Wake drain
        if sleepGuardTurnOffBluetooth && bluetooth.isAvailable && bluetooth.isPowerOn {
            self.wasBluetoothTurnedOffBySleepGuard = true
            bluetooth.isPowerOn = false
        }
    }

    @objc func handleDidWake(_ notification: Notification) {
        systemAsleep = false
        // Time asleep does not count as "running on battery": a dock often brings the displays back seconds before power.
        onBatterySince = nil
        syncPollingTimer()
        // 1. Always refresh battery state and re-enforce SMC limit immediately upon wake
        lastAppliedInhibitState = nil
        refreshBatteryInfo()
        let slept = lastWillSleepDate.map { "\(Int(Date().timeIntervalSince($0)))s" } ?? "unknown"
        appLog("☀️ System woke after \(slept). level=\(currentLevel)% power=\(isPluggedIn ? "AC" : "battery")")
        lastWillSleepDate = nil
        checkSMCBypassStatus()
        evaluatePowerManagement()
        checkAutoCalibrationSchedule()

        // 2. Sleep Guard Bluetooth restoration & report (always turn it back on, even if the guard was just switched off)
        restoreBluetoothIfNeeded()
        guard isSleepGuardEnabled else { return }

        // Calculate sleep duration & battery delta
        if let sDate = sleepDate {
            let elapsed = Date().timeIntervalSince(sDate)
            let hours = Int(elapsed) / 3600
            let mins = (Int(elapsed) % 3600) / 60
            let record = SleepRecord(seconds: Int(elapsed), from: sleepBatteryLevel, to: currentLevel)
            let drainText = Self.sleepDrainText(from: record.from, to: record.to)
            self.lastSleepRecord = record
            UserDefaults.standard.set(try? JSONEncoder().encode(record), forKey: "battery_last_sleep_record")

            if isSmartAlertsEnabled && record.seconds >= Self.sleepReportMinimumSeconds {
                sendNotification("sleep-report",
                    title: tr("Sleep Guard: sleep report"),
                    body: tr("The Mac slept for \(hours)h\(mins)m. \(drainText).")
                )
            }
            self.sleepDate = nil
        }
    }

    // MARK: - Polling Timer (Dynamic & Energy-Aware)

    public func setPopoverVisible(_ visible: Bool) {
        isPopoverVisible = visible
        if visible {
            offerHelperUpdateIfNeeded()
            refreshBatteryInfo()
            checkSMCBypassStatus()
            evaluatePowerManagement()
            updateAppNapProtection()
        }
        syncPollingTimer()
    }

    public func startPolling() {
        syncPollingTimer()
    }

    private func syncPollingTimer() {
        let desiredInterval: TimeInterval
        if isAdjustingChargeLimit ||
            (isLowChargeHoldEnabled && followsSystemChargeLimit && isPluggedIn && isHelperInstalled && !drainFailed) {
            desiredInterval = 3.5
        } else if !hasBattery {
            desiredInterval = 0
        } else if isPopoverVisible {
            desiredInterval = 3.5
        } else if isCalibrating || isAutoCalibrationEnabled || (returnsToLimitAfterFullCharge && pendingGaugeReturnLimit != nil && isPluggedIn) ||
                    (!followsSystemChargeLimit && isPluggedIn && (isProtectionEnabled || isTopUpActive)) {
            // With the popover closed and the charger plugged in, only check in-process every 20 s (no child process);
            // plug/unplug/percentage changes are already reported instantly by IOPSNotification.
            desiredInterval = 20.0
        } else {
            // On battery or with protection off while the popover is closed: no timer wakeups, relying entirely on IOPSNotification + didWake.
            desiredInterval = 0
        }

        if desiredInterval <= 0 || systemAsleep {
            timer?.invalidate()
            timer = nil
            timerInterval = 0
            return
        }

        guard timer == nil || timerInterval != desiredInterval else { return }
        timer?.invalidate()
        timerInterval = desiredInterval
        let t = Timer(timeInterval: desiredInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshBatteryInfo()
                self.checkSMCBypassStatus()
                self.checkAutoCalibrationSchedule()
                self.evaluatePowerManagement()
                self.updateAppNapProtection()
                self.syncPollingTimer()
            }
        }
        t.tolerance = desiredInterval >= 15.0 ? 4.0 : 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func setIfChanged<T: Equatable>(_ target: inout T, _ newValue: T) {
        if target != newValue {
            target = newValue
        }
    }

    // MARK: - Battery Health

    /// How often the daily log and macOS's "Maximum Capacity" are read again; they change over days, not minutes.
    static let systemHealthInterval: TimeInterval = 3600
    private var lastSystemHealthRead: Date = .distantPast
    private var systemHealthTask: Task<Void, Never>?

    private func updateHealth() {
        if let health = capacity.healthPercent { setIfChanged(&self.healthPercent, health) }
        setIfChanged(&self.isHealthEstimated, capacity.isEstimate)
    }

    private func refreshSystemHealthIfDue(now: Date = Date()) {
        guard systemHealthTask == nil, now.timeIntervalSince(lastSystemHealthRead) >= Self.systemHealthInterval else { return }
        lastSystemHealthRead = now
        systemHealthTask = Task { [weak self] in
            await self?.refreshSystemHealth()
            self?.systemHealthTask = nil
        }
    }

    /// Reads the daily log and macOS's "Maximum Capacity" off the main thread. A failed read keeps the last known value.
    package func refreshSystemHealth() async {
        let reader = services.healthReader
        let (average, percent) = await Task.detached(priority: .utility) {
            (reader.dailyAverageCapacity(), reader.maximumCapacityPercent())
        }.value
        var capacity = self.capacity
        capacity.dailyAverage = average ?? capacity.dailyAverage
        capacity.systemPercent = percent ?? capacity.systemPercent
        setIfChanged(&self.capacity, capacity)
        updateHealth()
    }

    // MARK: - IOKit Battery Status Query

    public func refreshBatteryInfo() {
        let result = services.reader.read()
        switch result {
        case .noBattery:
            measuredChargeLevel = nil
            // Desktop Macs (Mac mini, Mac Studio, iMac, Mac Pro) have no internal battery.
            setIfChanged(&self.hasBattery, false)
            setIfChanged(&self.isPluggedIn, true)
            setIfChanged(&self.isCharging, false)
            setIfChanged(&self.isFullyCharged, true)
            setIfChanged(&self.currentLevel, 100)
            setIfChanged(&self.statusMessage, tr("Direct AC Power (Desktop Mac)"))
            syncPollingTimer()
            updateAppNapProtection()
            return
        case .unavailable:
            measuredChargeLevel = nil
            setIfChanged(&self.hasBattery, true)
            return
        case .snapshot(let reading):
            apply(reading)
        }
    }

    private func apply(_ reading: BatterySnapshot) {
        setIfChanged(&self.hasBattery, true)

        measuredChargeLevel = reading.currentCapacity
        isAdapterPhysicallyConnected = reading.isAdapterPhysicallyConnected
        hasAdapterDetails = (reading.adapterWatts ?? 0) > 0
        setIfChanged(&self.currentLevel, reading.currentCapacity ?? self.currentLevel)
        setIfChanged(&self.maxCapacityPercent, reading.maxCapacity ?? 100)
        setIfChanged(&self.nominalCapacity, reading.nominalChargeCapacity ?? self.nominalCapacity)
        setIfChanged(&self.designCapacity, reading.designCapacity ?? self.designCapacity)
        setIfChanged(&self.cycleCount, reading.cycleCount ?? self.cycleCount)
        setIfChanged(&self.designCycleCount, reading.designCycleCount ?? self.designCycleCount)
        var capacity = self.capacity
        capacity.design = reading.designCapacity ?? capacity.design
        capacity.nominal = reading.nominalChargeCapacity ?? capacity.nominal
        capacity.fullCharge = reading.fullChargeCapacity ?? capacity.fullCharge
        setIfChanged(&self.capacity, capacity)
        updateHealth()
        refreshSystemHealthIfDue()
        let rawCharging = reading.isCharging
        setIfChanged(&self.isPluggedIn, reading.isExternalConnected)
        setIfChanged(&self.isFullyCharged, reading.isFullyCharged)
        setIfChanged(&self.timeRemaining, reading.timeRemaining)
        logPowerTransitionIfNeeded()

        // If not physically plugged in or protection is disabled, bypass cannot be active
        if !self.isPluggedIn || !self.isProtectionEnabled {
            setIfChanged(&self.isBypassActive, false)
        }

        // Newer macOS no longer reports "Temperature" here: ThermalManager (SMC/HID) supplies it when missing.
        self.hasIOKitTemperature = reading.temperatureCelsius != nil
        if let t = reading.temperatureCelsius, abs(self.temperature - t) >= 0.05 { self.temperature = t }
        if let v = reading.voltage, abs(self.voltage - v) >= 0.01 { self.voltage = v }

        // Signed: negative = discharging, positive = charging, 0 = bypass
        if let amps = reading.amperageMilliamps {
            setIfChanged(&self.amperage, amps)
        }

        // Live Wattage = Voltage (V) * abs(Amperage (A))
        let newWattage = (self.voltage * Double(abs(self.amperage))) / 1000.0
        if abs(self.wattage - newWattage) >= 0.05 {
            self.wattage = newWattage
        }

        // Responsive charging detection: even if macOS IsCharging flag is delayed, positive current means charging
        let nextCharging = rawCharging || (self.isPluggedIn && self.amperage > 50)
        setIfChanged(&self.isCharging, nextCharging)

        // Adapter details (only valid when plugged in)
        if self.isPluggedIn {
            if let watts = reading.adapterWatts {
                setIfChanged(&self.adapterWatts, watts)
                setIfChanged(&self.adapterDescription, reading.adapterDescription ?? "USB-C PD")
                setIfChanged(&self.adapterSerial, reading.adapterSerial ?? "")
            }
        } else {
            setIfChanged(&self.adapterWatts, 0)
            setIfChanged(&self.adapterDescription, "")
            setIfChanged(&self.adapterSerial, "")
        }

        setIfChanged(&self.batterySerial, reading.serial ?? self.batterySerial)
        setIfChanged(&self.gasGaugeChip, reading.deviceName ?? self.gasGaugeChip)

        if isPopoverVisible {
            self.lastUpdated = Date()
        }
        checkTemperatureAlert()
        checkSmartSafetyAlerts()
    }

    /// Writes one line per power-source change (AC ↔ battery, adapter seen or lost), so alerts and charge-limit
    /// actions in the log can be matched to what the hardware reported at the time.
    private func logPowerTransitionIfNeeded() {
        let source = isPluggedIn ? "AC" : "battery"
        let adapter = isAdapterPhysicallyConnected.map { $0 ? "present" : "absent" } ?? "unknown"
        let state = "\(source) adapter=\(adapter) adapterDetails=\(hasAdapterDetails) disabledByApp=\(adapterDisabledByApp)"
        guard state != lastLoggedPowerState else { return }
        lastLoggedPowerState = state
        appLog("🔌 Power: \(state) level=\(currentLevel)%")
    }

    // MARK: - Smart Safety & Anti-Wear Alerts

    private func checkSmartSafetyAlerts() {
        // Battery events also arrive during Dark Wakes, when nobody is looking and displays can be listed as awake.
        guard isSmartAlertsEnabled && hasBattery, !systemAsleep, !isAdjustingChargeLimit,
              !adapterDisabledByApp, !adapterCommandInFlight else { return }

        // A cleared ExternalConnected flag alone is not proof of running on battery: a MagSafe or USB-C connector
        // can lose contact for about a second, and IOKit lags behind an SMC adapter restore.
        // Require no physical adapter either, and let that state last before alerting.
        let now = Date()
        let adapterPresent = isAdapterPhysicallyConnected == true || hasAdapterDetails
        if isPluggedIn || adapterPresent {
            onBatterySince = nil
        } else if onBatterySince == nil {
            onBatterySince = now
        }
        let onBattery = onBatterySince.map { now.timeIntervalSince($0) >= Self.onBatteryAlertDelay } ?? false

        // 1. Alert: External display active but running on battery (not plugged in)
        // While the power state settles (just unplugged, or just woke up) the current episode neither starts nor ends.
        let displays = onBattery ? externalDisplayProbe() : ExternalDisplayState()
        if onBatterySince == nil || (onBattery && displays.online.isEmpty) {
            hasAlertedExternalDisplay = false
        } else if !hasAlertedExternalDisplay && !displays.awake.isEmpty {
            hasAlertedExternalDisplay = true
            let batterySeconds = onBatterySince.map { Int(now.timeIntervalSince($0)) } ?? 0
            appLog("External display alert: online=\(displays.online) awake=\(displays.awake) externalConnected=\(isPluggedIn) " +
                   "adapterPresent=\(adapterPresent) onBatteryFor=\(batterySeconds)s level=\(currentLevel)%")
            sendNotification("external-display-on-battery",
                title: tr("External display in use on battery"),
                body: tr("An external display drains the battery faster and heats the Mac. Plug in to run on AC power.")
            )
        }

        // 2. Alert: Low battery warning to prevent deep discharge (<20% and <10%)
        if onBattery {
            if currentLevel <= 10 {
                if lastLowBatteryAlertLevel != 10 {
                    lastLowBatteryAlertLevel = 10
                    sendNotification("battery-10",
                        title: tr("Battery at 10%"),
                        body: tr("Plug in now to avoid an abrupt shutdown that can damage the battery.")
                    )
                }
            } else if currentLevel <= 20 {
                if lastLowBatteryAlertLevel != 20 {
                    lastLowBatteryAlertLevel = 20
                    sendNotification("battery-20",
                        title: tr("Low battery (20%)"),
                        body: tr("Plug in to avoid deep discharge that wears the battery.")
                    )
                }
            } else {
                lastLowBatteryAlertLevel = nil
            }
        } else if onBatterySince == nil {
            lastLowBatteryAlertLevel = nil
        }

        // 3. Another app keeps the Mac awake on battery with the screen off
        checkSleepBlockers(onBattery: onBattery, now: now)

        // 4. Informational Alert: Reached limit with AC Bypass active
        if isPluggedIn && isBypassActive && currentLevel >= chargeLimit {
            let last = UserDefaults.standard.object(forKey: "battery_lock_notice_date") as? Date
            if !hasAlertedBypassThisSession {
                hasAlertedBypassThisSession = true
                guard last == nil || Date().timeIntervalSince(last!) > Self.lockNoticeMinInterval else { return }
                UserDefaults.standard.set(Date(), forKey: "battery_lock_notice_date")
                sendNotification("charge-locked",
                    title: tr("Charge locked at \(chargeLimit)%"),
                    body: tr("The battery stopped charging; the Mac runs directly on AC power to protect it.")
                )
            }
        } else if !isPluggedIn || currentLevel < (chargeLimit - 10) {
            hasAlertedBypassThisSession = false
        }
    }

    private func checkSleepBlockers(onBattery: Bool, now: Date) {
        guard onBattery && !systemAsleep && displaysAsleepProbe() else {
            resetSleepBlockerEpisode()
            return
        }
        if displaysOffOnBatterySince == nil {
            displaysOffOnBatterySince = now
            displaysOffStartLevel = currentLevel
        }
        guard !hasAlertedSleepBlocker, let since = displaysOffOnBatterySince,
              now.timeIntervalSince(since) >= Self.sleepBlockerAlertDelay else { return }
        let blockers = services.sleepBlockers.currentBlockers()
        guard !blockers.isEmpty else { return }
        hasAlertedSleepBlocker = true
        let names = blockers.map(\.appName).joined(separator: ", ")
        let minutes = Int(now.timeIntervalSince(since)) / 60
        let from = displaysOffStartLevel ?? currentLevel
        appLog("Sleep blocked on battery: screen off \(minutes) min, \(from)% -> \(currentLevel)%, " +
               "blockers=\(blockers.map { "\($0.appName)(\($0.pid))" })")
        sendNotification("sleep-blocked-on-battery",
            title: tr("\(names) is keeping the Mac awake"),
            body: tr("The screen has been off for \(minutes) min on battery (\(from)% → \(currentLevel)%). Quit it or plug in so the Mac can sleep.")
        )
    }

    private func resetSleepBlockerEpisode() {
        sleepBlockerCheck?.cancel()
        sleepBlockerCheck = nil
        displaysOffOnBatterySince = nil
        displaysOffStartLevel = nil
        hasAlertedSleepBlocker = false
    }

    // MARK: - Temperature Safety Alerts

    private func checkTemperatureAlert() {
        guard isTempAlertEnabled && temperature >= tempAlertThreshold else { return }

        let now = Date()
        if let last = lastTempAlertDate, now.timeIntervalSince(last) < 600 {
            return // Wait at least 10 minutes between alerts
        }
        lastTempAlertDate = now

        let tempStr = String(format: "%.1f°C", temperature)
        sendNotification("battery-hot",
            title: tr("Battery is hot (\(tempStr))"),
            body: tr("Give the Mac some airflow or pause heavy tasks. See Hardware → Monitor for details.")
        )
    }

    private func sendNotification(_ id: String, title: String, body: String) {
        Notifier.send(id, title: title, body: body)
    }

    /// Reads the SMC charge-lock state directly in-process through IOKit AppleSMC (no child process, no sudo).
    /// Returns `nil` when the device has no SMC key at all (then fall back to PowerUI MCL).
    private func readHardwareBypassInProcess() -> Bool? {
        SMCChargeState.isBypassed(services.smc)
    }

    public func checkSMCBypassStatus() {
        // If protection is disabled by user, bypass is NEVER active
        guard isProtectionEnabled, !followsSystemChargeLimit else {
            setIfChanged(&self.isBypassActive, false)
            return
        }

        // 1. Read directly from IOKit AppleSMC in-process (no child process, no sudo)
        if let smcBypassed = readHardwareBypassInProcess() {
            // If the level is at/over the limit while the charge current stays above 120 mA, the hardware was reset (MagSafe/USB-C PD replugged)
            if currentLevel >= chargeLimit && amperage > 120 {
                consecutiveChargeSpikes += 1
            } else {
                consecutiveChargeSpikes = 0
            }
            let activelyChargingPastLimit = isPluggedIn && (currentLevel >= chargeLimit) && (isCharging || consecutiveChargeSpikes >= 2)
            setIfChanged(&self.isBypassActive, smcBypassed && isPluggedIn && !activelyChargingPastLimit)
            return
        }

        // 2. Fallback when SMC register is unavailable (Native PowerUI only)
        if ceiling.isSupported && chargeLimit >= 80 {
            let enabled = ceiling.isCurrentlyEnabled()
            let limit = ceiling.currentLimit()
            if enabled && limit <= self.chargeLimit && self.currentLevel >= self.chargeLimit && !self.isCharging {
                setIfChanged(&self.isBypassActive, self.isPluggedIn)
                return
            }
        }
        setIfChanged(&self.isBypassActive, false)
    }

    // MARK: - Power & Limiter Evaluation

    /// Shares adapter ownership between the legacy one-time discharge and the opt-in charge band.
    private func updateChargeLimitDischarge() -> Bool {
        let level = measuredChargeLevel.flatMap { (0...100).contains($0) ? $0 : nil }
        let holding = followsSystemChargeLimit && (isLowChargeHoldEnabled || isReturningAfterGaugeCharge)
        let enabled = hasBattery && !systemAsleep && !isRemovingHelper && calibrationState == .idle &&
            (holding ? isHelperInstalled && !drainFailed && supportsLowChargeHold
                     : !followsSystemChargeLimit && isProtectionEnabled && !isTopUpActive)
        let target = holding ? (isReturningAfterGaugeCharge ? (systemChargeLimit ?? lowChargeTarget) : lowChargeBand.lowerBound) : chargeLimit
        if isDrainingToChargeLimit {
            if isReturningAfterGaugeCharge && (!returnsToLimitAfterFullCharge || systemChargeLimit != pendingGaugeReturnLimit) {
                isReturningAfterGaugeCharge = false
                clearPendingGaugeReturn()
                isDrainingToChargeLimit = false
                isRestoringChargeLimitAdapter = true
                restoreChargeLimitAdapter()
                return true
            }
            if holding && (level == nil || (adapterDisabledByApp && !adapterCommandInFlight &&
                services.smc.readKeyBytes("CHIE") != [0x08])) {
                drainFailed = true
            }
            // CHIE clears both IOKit connection flags on some Macs, while the adapter details remain.
            if enabled, !drainFailed, isAdapterPhysicallyConnected != false || hasAdapterDetails, let level, level > target {
                statusMessage = tr("Discharging to \(target) %")
                return true
            }
            isDrainingToChargeLimit = false
            if isReturningAfterGaugeCharge {
                isReturningAfterGaugeCharge = false
                clearPendingGaugeReturn()
            }
            isRestoringChargeLimitAdapter = true
            restoreChargeLimitAdapter()
            return true
        }
        if isRestoringChargeLimitAdapter {
            if !adapterCommandInFlight { restoreChargeLimitAdapter() }
            return true
        }
        guard enabled, isPluggedIn, isAdapterPhysicallyConnected != false, let level else { return false }
        if !holding && level <= target { drainRequested = false }
        let shouldStart = holding
            ? level >= (isReturningAfterGaugeCharge ? 100 : lowChargeBand.upperBound)
            : drainRequested && level > target
        if isHelperInstalled, !adapterCommandInFlight, !drainFailed,
           shouldStart {
            drainRequested = false
            isDrainingToChargeLimit = true
            statusMessage = tr("Discharging to \(target) %")
            appLog("Charge limit: discharging from \(level)% to \(target)%")
            syncPollingTimer()
            updateAppNapProtection()
            adapterController.disconnect { [weak self] succeeded in
                guard let self else { return }
                if !succeeded {
                    self.isDrainingToChargeLimit = false
                    self.drainFailed = true
                    self.syncPollingTimer()
                    self.updateAppNapProtection()
                }
                self.recordChargeHistory(failed: !succeeded)
                self.refreshBatteryInfo()
                self.evaluatePowerManagement()
            }
            return true
        }
        if !holding && usesAdapterForChargeLimit {
            if let actual = firmwareChargeLimit {
                statusMessage = tr("One-time discharge to \(target) % · macOS can recharge to \(actual) %")
            } else if drainFailed {
                statusMessage = tr("Could not discharge to \(target) %")
            }
            return true
        }
        return false
    }

    private func restoreChargeLimitAdapter() {
        statusMessage = tr("Restoring adapter power")
        adapterController.restore { [weak self] succeeded in
            guard let self else { return }
            self.recordChargeHistory(failed: !succeeded)
            self.isRestoringChargeLimitAdapter = !succeeded
            self.drainFailed = self.drainFailed || !succeeded
            self.syncPollingTimer()
            self.updateAppNapProtection()
            if succeeded {
                appLog("Charge limit: restored adapter power")
                self.refreshBatteryInfo()
                self.evaluatePowerManagement()
            } else {
                self.statusMessage = tr("Could not restore adapter power")
            }
        }
    }

    public func evaluatePowerManagement() {
        syncLidAwake()
        if followsSystemChargeLimit && hasBattery { refreshSystemChargeLimit() }
        if followsSystemChargeLimit && returnsToLimitAfterFullCharge && !isCalibrating && !isAdjustingChargeLimit {
            if let originalLimit = pendingGaugeReturnLimit {
                guard measuredChargeLevel != nil else { return }
                if isReturningAfterGaugeCharge && (!isPluggedIn || currentLevel <= originalLimit) {
                    clearPendingGaugeReturn()
                    isReturningAfterGaugeCharge = false
                    updateAppNapProtection()
                }
                guard pendingGaugeReturnLimit != nil else { return }
                if systemChargeLimit != originalLimit || !isPluggedIn || currentLevel < 100 {
                    clearPendingGaugeReturn()
                    isReturningAfterGaugeCharge = false
                } else if isFullyCharged && !isCharging && amperage <= 50 {
                    isReturningAfterGaugeCharge = true
                    statusMessage = tr("Returning to your macOS charge limit")
                    if updateChargeLimitDischarge() {
                        syncPollingTimer()
                        updateAppNapProtection()
                        return
                    }
                    isReturningAfterGaugeCharge = false
                }
            } else if autoReturnAfterGaugeCharge, let limit = systemChargeLimit, limit < 100,
                      isPluggedIn, currentLevel == 100, isFullyCharged, !isCharging, amperage <= 50 {
                UserDefaults.standard.set(limit, forKey: Self.pendingGaugeReturnLimitKey)
                syncPollingTimer()
            }
        }
        if updateChargeLimitDischarge() { return }
        guard hasBattery else {
            setIfChanged(&self.isBypassActive, false)
            setIfChanged(&statusMessage, tr("Direct AC Power (Desktop Mac)"))
            return
        }
        if isCalibrating {
            recordChargeHistory()
            if followsSystemChargeLimit {
                guard measuredChargeLevel != nil else { return }
                if previousSystemCalibrationLimit != nil, let limit = systemChargeLimit, limit != 100 {
                    appLog("Calibration: macOS charge limit changed during calibration")
                    cancelCalibration()
                    return
                }
                if calibrationState == .resting && !isCalibrationChargeFull {
                    restingTimer?.invalidate()
                    restingTimer = nil
                    calibrationState = .charging
                }
                if !isPluggedIn && !adapterDisabledByApp && (calibrationState == .charging || currentLevel <= CalibrationMachine.dischargeTarget) {
                    let message = tr("Plug in the charger to continue calibration.")
                    if calibrationMessage != message {
                        sendNotification("calibration-message", title: tr("Battery calibration"), body: message)
                        calibrationMessage = message
                    }
                    return
                }
                if calibrationState == .charging && currentLevel == 100 && !isCalibrationChargeFull {
                    // macOS tops off at 100 % before it reports a full charge; replace a stale "plug in" message.
                    setIfChanged(&calibrationMessage, tr("Step 2/3: Finishing the charge at 100%..."))
                    return
                }
            }
            let step = CalibrationMachine.step(CalibrationInput(
                phase: CalibrationPhase(rawValue: calibrationState.rawValue) ?? .idle,
                level: currentLevel, isPluggedIn: isPluggedIn, isHelperInstalled: isHelperInstalled,
                adapterDisabledByApp: adapterDisabledByApp, adapterCommandInFlight: adapterCommandInFlight,
                dischargeUnsupported: dischargeUnsupported || (followsSystemChargeLimit && !supportsLowChargeHold)))
            apply(step)
            return
        }
        if followsSystemChargeLimit {
            recordChargeHistory()
            if isLowChargeHoldEnabled && (drainFailed || !isHelperInstalled || !supportsLowChargeHold) {
                setIfChanged(&statusMessage, tr("\(lowChargeTarget) % hold paused. macOS is managing charging."))
            } else {
                setIfChanged(&statusMessage, isPluggedIn ? (isCharging ? tr("Charging") : tr("Not charging")) : tr("On battery"))
            }
            return
        }
        recordChargeHistory()
        guard isHelperInstalled || (ceiling.isSupported && chargeLimit >= 80) else {
            setIfChanged(&statusMessage, tr("Permission needed for SMC power protection"))
            return
        }

        // Normal power state
        if !isPluggedIn {
            setIfChanged(&self.isBypassActive, false)
            // Keep firmware ceiling armed even while on battery if protection is enabled,
            // so plugging in while asleep won't overshoot the limit
            if isProtectionEnabled && !isTopUpActive && ceiling.isSupported && chargeLimit >= 80 {
                if !ceiling.isCurrentlyEnabled() || ceiling.currentLimit() != chargeLimit {
                    _ = ceiling.setLimit(chargeLimit)
                }
            }
            setIfChanged(&statusMessage, tr("On battery (\(currentLevel)%)"))
            return
        }

        // Plugged in: pure decision from ChargePolicy
        let d = ChargePolicy.decide(ChargeInput(
            isProtectionEnabled: isProtectionEnabled, isTopUpActive: isTopUpActive, level: currentLevel,
            limit: chargeLimit, isBypassActive: isBypassActive, isCharging: isCharging, amperage: amperage))
        setChargingInhibited(d.inhibit, forceImmediate: d.forceImmediate)
        if d.finishTopUp { isTopUpActive = false }
        let lvl = currentLevel, lim = chargeLimit
        switch d.status {
        case .topUpDone: setIfChanged(&statusMessage, tr("Fully charged 100%"))
        case .topUpInProgress: setIfChanged(&statusMessage, tr("Temporary top-up (\(lvl)%)"))
        case .chargingAboveLimit: setIfChanged(&statusMessage, tr("Charging above the \(lim) % limit"))
        case .applyingLimit: setIfChanged(&statusMessage, tr("Applying the \(lim) % charge limit"))
        case .lockedAtLimit: setIfChanged(&statusMessage, tr("Charging stopped · Limit \(lim) %"))
        case .rechargingToLimit: setIfChanged(&statusMessage, tr("Recharging up to \(lim)% (\(lvl)%)"))
        case .holdDirectAC: setIfChanged(&statusMessage, tr("Direct AC Power (\(lvl)%)"))
        case .chargingToLimit: setIfChanged(&statusMessage, tr("Charging to \(lim)% (\(lvl)%)"))
        case .standardCharging:
            setIfChanged(&statusMessage, isFullyCharged ? tr("Fully charged 100%") : tr("Standard charging (\(lvl)%)"))
        }
        if drainFailed && lvl > lim && isProtectionEnabled && !isTopUpActive {
            statusMessage = tr("Could not discharge to \(lim) %")
        }
    }

    /// Executes the effects requested by CalibrationMachine.
    private func apply(_ step: CalibrationStep) {
        if followsSystemChargeLimit && calibrationState == .discharging && step.phase == .charging,
           !allowNativeCalibrationCharge() {
            return
        }
        if let phase = CalibrationState(rawValue: step.phase.rawValue) { calibrationState = phase }
        let lvl = currentLevel
        switch step.message {
        case .drainingOnAdapter: calibrationMessage = tr("Step 1/3: Discharging battery to 20% (Currently: \(lvl)%)")
        case .unplugAndDischarge: calibrationMessage = tr("Step 1/3: Unplug and discharge to 20% (Currently: \(lvl)%)")
        case .dischargingOnBattery: calibrationMessage = tr("Step 1/3: Discharging battery to 20% (Currently: \(lvl)%)")
        case .charging: calibrationMessage = tr("Step 2/3: Charging to 100% (Currently: \(lvl)%)")
        case .resting: calibrationMessage = tr("Step 3/3: Holding 100% for 15 min to stabilize chemistry...")
        case .none: break
        }
        for action in step.actions {
            switch action {
            case .setChargingInhibited(let inhibit, let force):
                setChargingInhibited(inhibit, forceImmediate: force)
            case .engageAdapterDisable:
                engageAdapterDisable()
            case .releaseAdapterThenCharge:
                releaseAdapter { [weak self] in
                    guard let self else { return }
                    if !self.followsSystemChargeLimit { self.setChargingInhibited(false, forceImmediate: true) }
                }
            case .notifyReached20(let continuous):
                let reconnectMessage = followsSystemChargeLimit
                    ? tr("Plug in the charger to continue calibration.")
                    : tr("Plug in the charger so LeanMac can charge to 100%, then lock back at \(chargeLimit)%.")
                sendNotification("calibration-reached-20",
                    title: tr("Calibration: reached 20%"),
                    body: continuous ? tr("Now charging to 100%.") : reconnectMessage)
            case .notifyReached100:
                sendNotification("calibration-reached-100",
                    title: tr("Calibration: reached 100%"),
                    body: tr("Holding 100% for 15 minutes."))
            case .startRestTimer(let seconds):
                restingTimer?.invalidate()
                restingTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(seconds), repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.completeCalibration() }
                }
            }
        }
    }

    // MARK: - SMC Charging Inhibit Control

    public func setChargingInhibited(_ inhibit: Bool, forceImmediate: Bool = false) {
        guard !followsSystemChargeLimit, !isRemovingHelper else { return }
        let now = Date()
        let cooldownElapsed = now.timeIntervalSince(lastSMCWriteDate) >= 10.0
        let stateOrLimitChanged = (lastAppliedInhibitState != inhibit) || (lastAppliedLimit != chargeLimit)
        let shouldWriteSMC = stateOrLimitChanged || (forceImmediate && cooldownElapsed)

        if !inhibit {
            setIfChanged(&self.isBypassActive, false)
            // Determine whether we are recharging up to `chargeLimit` (keep ceiling armed!)
            // vs. completely unlocking to 100% (Protection OFF, Top-Up 100%, or Calibration charging)
            let keepCeilingArmed = isProtectionEnabled && !isTopUpActive && !isCalibrating

            if keepCeilingArmed {
                // Keep firmware ceiling (CHLT / PowerUI) armed at `chargeLimit` so Mac stops at `chargeLimit` even during Sleep!
                if ceiling.isSupported && chargeLimit >= 80 {
                    if stateOrLimitChanged || !ceiling.isCurrentlyEnabled() || ceiling.currentLimit() != chargeLimit {
                        _ = ceiling.setLimit(chargeLimit)
                    }
                }
            } else {
                // Full 100% unlock: disable native macOS PowerUI MCL
                if ceiling.isSupported {
                    if stateOrLimitChanged || ceiling.isCurrentlyEnabled() {
                        _ = ceiling.disable()
                    }
                }
            }

            // Only run the sudo helper right after a state change / unlock, or when the SMC read shows the switch is still closed
            let hardwareStillInhibited = (readHardwareBypassInProcess() == true)
            if isHelperInstalled && (shouldWriteSMC || (hardwareStillInhibited && cooldownElapsed)) {
                lastAppliedInhibitState = false
                lastAppliedLimit = chargeLimit
                lastSMCWriteDate = now
                let targetCeiling = keepCeilingArmed ? chargeLimit : 100
                helperQueue.async {
                    let (_, code) = self.helper.run(.chargeOn(ChargeLimit(clamping: targetCeiling)))
                    DispatchQueue.main.async {
                        self.recordChargeHistory(failed: code != 0)
                        self.setIfChanged(&self.isBypassActive, false)
                        self.refreshBatteryInfo()
                    }
                }
            }
            return
        }

        // Inhibit = true (Lock charging at specified limit & switch to Direct AC Power)
        // Layer 1: Arm Native PowerUI / CHLT firmware ceiling (for macOS 15+ / sleep persistence)
        var nativeSuccess = false
        if ceiling.isSupported && chargeLimit >= 80 {
            if !ceiling.isCurrentlyEnabled() || ceiling.currentLimit() != chargeLimit {
                nativeSuccess = ceiling.setLimit(chargeLimit)
            } else {
                nativeSuccess = true
            }
        }

        // Layer 2: ALWAYS enforce SMC hardware cut-off switches (CHTE / CH0B / bfF0) via root helper
        // when state/limit changes or in-process read detects bypass is missing / still charging (0 background spam when already locked!).
        if isHelperInstalled {
            let needsLockWrite = shouldWriteSMC || (!isBypassActive && cooldownElapsed) || ((isCharging || amperage > 120) && cooldownElapsed)
            if needsLockWrite {
                lastAppliedInhibitState = true
                lastAppliedLimit = chargeLimit
                lastSMCWriteDate = now
                let limitToLock = chargeLimit
                let command = HelperCommand.chargeOff(ChargeLimit(clamping: limitToLock))
                helperQueue.async {
                    let (out, code) = self.helper.run(command)
                    DispatchQueue.main.async {
                        self.recordChargeHistory(failed: code != 0 && !nativeSuccess)
                        if code == 0 {
                            self.setIfChanged(&self.isBypassActive, self.isPluggedIn)
                            self.updateAppNapProtection()
                        } else if !nativeSuccess {
                            if self.chargeLimit == limitToLock, !self.legacyLimitRejected {
                                self.legacyLimitRejected = true
                                self.evaluatePowerManagement()
                            }
                            AppErrors.record("battery.charge-inhibit", "Charge limit could not be applied",
                                             message: "setChargingInhibited(true) failed with code \(code): \(out.prefix(500))")
                        }
                    }
                }
            }
        } else if nativeSuccess {
            setIfChanged(&self.isBypassActive, self.isPluggedIn)
        }
    }

    /// Called synchronously on quit (`applicationWillTerminate`) to release the hardware switches `CHTE`/`CH0B`,
    /// so the Mac is not left with charging cut after LeanMac quits, while keeping the `CHLT` ceiling if protection is on.
    public func restoreOnTerminateSync() {
        restoreBluetoothIfNeeded()
        if isLidAwakeActive || lidAwakeCommandInFlight {
            _ = helperQueue.sync { helper.run(.lidAwakeOff) }
        }
        guard hasBattery, !isRemovingHelper else { return }
        restoreAdapterBeforeSuspending()
        if followsSystemChargeLimit {
            restoreSystemLimitAfterCalibration()
            return
        }
        let keepCeiling = isProtectionEnabled && !isTopUpActive
        if keepCeiling {
            if ceiling.isSupported && chargeLimit >= 80 {
                _ = ceiling.setLimit(chargeLimit)
            }
            if isHelperInstalled {
                _ = helperQueue.sync { helper.run(.chargeOn(ChargeLimit(clamping: chargeLimit))) }
            }
        } else {
            if ceiling.isSupported {
                _ = ceiling.disable()
            }
            if isHelperInstalled {
                _ = helperQueue.sync { helper.run(.chargeOn(ChargeLimit(clamping: 100))) }
            }
        }
    }

    // MARK: - Battery Calibration API & Auto-Scheduler

    private var isCalibrationChargeFull: Bool {
        isPluggedIn && measuredChargeLevel == 100 && isFullyCharged
    }

    private var previousSystemCalibrationLimit: Int? {
        let limit = UserDefaults.standard.integer(forKey: Self.calibrationPreviousLimitKey)
        return limit < 100 && Self.systemChargeLimits.contains(limit) ? limit : nil
    }

    private func allowNativeCalibrationCharge() -> Bool {
        guard let limit = systemChargeLimit else {
            cancelCalibration()
            calibrationError = tr("Could not read the macOS charge limit.")
            return false
        }
        guard limit < 100, ceiling.isCurrentlyEnabled() else { return true }
        // Save the original setting before changing it so the next launch can recover it after a crash.
        UserDefaults.standard.set(limit, forKey: Self.calibrationPreviousLimitKey)
        let changed = ceiling.setLimit(100)
        refreshSystemChargeLimit()
        guard changed, systemChargeLimit == 100 else {
            cancelCalibration()
            if calibrationError == nil { calibrationError = tr("macOS did not allow charging to 100% for calibration.") }
            return false
        }
        return true
    }

    @discardableResult
    private func restoreSystemLimitAfterCalibration() -> Bool {
        guard followsSystemChargeLimit, let previousLimit = previousSystemCalibrationLimit else { return true }
        refreshSystemChargeLimit()
        if systemChargeLimit == 100 || (systemChargeLimit == previousLimit && !ceiling.isCurrentlyEnabled()) {
            _ = ceiling.setLimit(previousLimit)
            refreshSystemChargeLimit()
        }
        // A different limit below 100% may have been set in System Settings during the cycle.
        guard let limit = systemChargeLimit, limit < 100,
              limit != previousLimit || ceiling.isCurrentlyEnabled() else {
            calibrationError = tr("Could not restore the macOS charge limit. Set it in Battery settings.")
            return false
        }
        UserDefaults.standard.removeObject(forKey: Self.calibrationPreviousLimitKey)
        calibrationError = nil
        return true
    }

    public func checkAutoCalibrationSchedule() {
        guard !isDrainingToChargeLimit, !isRestoringChargeLimitAdapter,
              isAutoCalibrationEnabled && calibrationState == .idle && (followsSystemChargeLimit || isHelperInstalled) else { return }
        guard let last = lastCalibrationDate else {
            lastCalibrationDate = Date()
            return
        }

        let now = Date()
        let daysPassed = Calendar.current.dateComponents([.day], from: last, to: now).day ?? 0

        if daysPassed >= calibrationIntervalDays {
            if followsSystemChargeLimit {
                startCalibration(isAutomatic: true)
                return
            }
            // Reached schedule!
            if currentLevel <= 25 && isPluggedIn {
                // Battery is already low and plugged in -> go straight to step 2 (charge to 100%)
                calibrationState = .charging
                calibrationMessage = tr("Step 2/3: Charging to 100% (Currently: \(currentLevel)%)")
                setChargingInhibited(false)
                sendNotification("calibration-started-auto",
                    title: tr("Calibration: started (Automatic)"),
                    body: tr("Battery is at \(currentLevel)%. LeanMac will charge to 100%, hold for 15 min, then lock at \(chargeLimit)%.")
                )
            } else if calibrationState == .idle {
                startCalibration(isAutomatic: true)
            }
        }
    }

    public func startCalibration(isAutomatic: Bool = false) {
        guard hasBattery, calibrationState == .idle, !isRemovingHelper, !isAdjustingChargeLimit else { return }
        calibrationError = nil
        if followsSystemChargeLimit {
            guard restoreSystemLimitAfterCalibration() else { return }
            dischargeUnsupported = !isHelperInstalled || !supportsLowChargeHold
            calibrationState = .discharging
            evaluatePowerManagement()
            syncPollingTimer()
            updateAppNapProtection()
            return
        }
        guard isHelperInstalled else {
            calibrationError = tr("SMC Helper required for calibration")
            return
        }

        if currentLevel <= 22 {
            // Battery is already low -> start the balancing charge immediately
            calibrationState = .charging
            calibrationMessage = tr("Step 2/3: Charging to 100% (Currently: \(currentLevel)%)")
            setChargingInhibited(false)
            sendNotification("calibration-started",
                title: tr("Calibration: started"),
                body: tr("Battery is at \(currentLevel)%. LeanMac will charge to 100%, hold for 15 min, then lock at \(chargeLimit)%.")
            )
            return
        }

        calibrationState = .discharging
        dischargeUnsupported = false
        calibrationMessage = tr("Step 1/3: Discharging battery to 20% (Currently: \(currentLevel)%)")
        setChargingInhibited(true)
        if isPluggedIn { engageAdapterDisable() }
        syncPollingTimer()
        updateAppNapProtection()

        let reason = isAutomatic ? tr("Scheduled every \(calibrationIntervalDays) days") : tr("Manual")
        sendNotification("calibration-started-reason",
            title: tr("Calibration: started (\(reason))"),
            body: tr("LeanMac will drain to 20%, charge to 100%, hold for 15 min, then lock at \(chargeLimit)%.")
        )
    }

    public func cancelCalibration() {
        calibrationState = .idle
        calibrationMessage = ""
        restingTimer?.invalidate()
        restingTimer = nil
        if followsSystemChargeLimit {
            restoreSystemLimitAfterCalibration()
            releaseAdapter { [weak self] in self?.evaluatePowerManagement() }
        } else {
            releaseAdapter { [weak self] in self?.evaluatePowerManagement() }
        }
        syncPollingTimer()
        updateAppNapProtection()
    }

    // MARK: - Discharge through the SMC (CHIE) while plugged in

    private func engageAdapterDisable() {
        guard isHelperInstalled else { return }
        adapterController.disconnect { [weak self] succeeded in
            guard let self else { return }
            if !succeeded { self.dischargeUnsupported = true }
            self.recordChargeHistory(failed: !succeeded)
            self.refreshBatteryInfo()
        }
    }

    private func releaseAdapter(then: (() -> Void)? = nil) {
        adapterController.restore { [weak self] succeeded in
            self?.recordChargeHistory(failed: !succeeded)
            self?.refreshBatteryInfo()
            if succeeded { then?() }
        }
    }

    private func restoreAdapterBeforeSuspending() {
        adapterController.restoreBeforeSuspending()
        guard isDrainingToChargeLimit || isRestoringChargeLimitAdapter else { return }
        if isDrainingToChargeLimit && !followsSystemChargeLimit { drainRequested = true }
        isDrainingToChargeLimit = false
        isRestoringChargeLimitAdapter = adapterController.isDisconnected
    }

    /// Called at launch: if the previous run died during a discharge, release the adapter right away.
    public func releaseAdapterOnLaunch() {
        restoreSystemLimitAfterCalibration()
        guard helper.isBinaryPresent else { return }
        let releaseLegacyInhibit = followsSystemChargeLimit && isProtectionEnabled && readHardwareBypassInProcess() == true
        let nativeLimit = releaseLegacyInhibit && ceiling.isCurrentlyEnabled() ? ceiling.currentLimit() : 100
        helperQueue.async {
            _ = self.helper.run(.dischargeOff)
            // A previous run may have died with the lid-closed mode on; it is turned on again below if still wanted.
            _ = self.helper.run(.lidAwakeOff)
            if releaseLegacyInhibit { _ = self.helper.run(.chargeOn(ChargeLimit(clamping: nativeLimit))) }
        }
    }

    func completeCalibration() {
        guard calibrationState == .resting else { return }
        if followsSystemChargeLimit {
            refreshBatteryInfo()
            guard isCalibrationChargeFull else {
                calibrationState = .charging
                evaluatePowerManagement()
                return
            }
            refreshSystemChargeLimit()
            if previousSystemCalibrationLimit != nil, let limit = systemChargeLimit, limit != 100 {
                cancelCalibration()
                return
            }
        }
        calibrationState = .completed
        self.lastCalibrationDate = Date()
        calibrationMessage = tr("🎉 Calibration complete! Next schedule in \(calibrationIntervalDays) days.")
        let notification: String
        if followsSystemChargeLimit {
            if restoreSystemLimitAfterCalibration(), isHelperInstalled, supportsLowChargeHold,
               let limit = systemChargeLimit, limit < 100 {
                // Finish the cycle at the user's limit: discharge from 100% on the adapter, as the return option does.
                UserDefaults.standard.set(limit, forKey: Self.pendingGaugeReturnLimitKey)
                returnsAfterCalibration = true
                notification = tr("Calibration complete. LeanMac now discharges to your \(limit) % macOS charge limit.")
            } else {
                notification = calibrationError ?? tr("Calibration complete.")
            }
        } else if isProtectionEnabled && !isTopUpActive {
            setChargingInhibited(true)
            notification = tr("The battery is calibrated. Charge locked again at \(chargeLimit)%.")
        } else {
            notification = tr("Calibration complete.")
        }
        sendNotification("calibration-complete", title: tr("Calibration: complete"), body: notification)
        syncPollingTimer()
        updateAppNapProtection()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            if self?.calibrationState == .completed {
                self?.calibrationState = .idle
                self?.calibrationMessage = ""
                self?.evaluatePowerManagement()
            }
        }
    }

    // MARK: - Helper Installation Check & Prompt

    public func checkHelperStatus(completion: ((Bool) -> Void)? = nil) {
        let exists = helper.isBinaryPresent
        guard exists else {
            self.isHelperInstalled = false
            self.helperVersion = 0
            if self.isProtectionEnabled {
                self.checkSMCBypassStatus()
                self.evaluatePowerManagement()
            }
            completion?(false)
            return
        }
        helperQueue.async {
            let (out, code) = self.helper.run(.version)
            let ver = PrivilegedHelper.parseVersion(output: out, exitCode: code)
            let isRealReady = (ver == PrivilegedHelper.requiredVersion)
            DispatchQueue.main.async {
                self.helperVersion = ver
                self.isHelperInstalled = isRealReady
                self.offerHelperUpdateIfNeeded()
                if self.isProtectionEnabled || self.isLowChargeHoldEnabled {
                    self.lastAppliedInhibitState = nil
                    self.checkSMCBypassStatus()
                    self.evaluatePowerManagement()
                    self.syncPollingTimer()
                    self.updateAppNapProtection()
                }
                completion?(isRealReady)
            }
        }
    }

    /// A newer app can need a newer helper. When that is detected, tell the user once per helper version and, while the
    /// popover is open (the user is present), start the normal install, which asks for the administrator password.
    /// If the user cancels, the Settings row keeps an "Update" button; nothing nags again for this helper version.
    private func offerHelperUpdateIfNeeded() {
        guard isHelperOutdated, !isInstallingHelper else { return }
        let key = "helper_update_offered_version"
        guard UserDefaults.standard.integer(forKey: key) != PrivilegedHelper.requiredVersion else { return }
        guard isPopoverVisible else {
            sendNotification("helper-update-needed", title: tr("LeanMac helper needs an update"),
                             body: tr("Open LeanMac to update the charge-limit helper."))
            return
        }
        UserDefaults.standard.set(PrivilegedHelper.requiredVersion, forKey: key)
        installHelper(enableChargeProtection: false)
    }

    public func installHelper(enableChargeProtection: Bool = true, completion: ((Bool) -> Void)? = nil) {
        guard !isRemovingHelper, !isInstallingHelper else { completion?(false); return }
        isInstallingHelper = true

        let helper = services.helper
        let installer = services.installer
        DispatchQueue.global(qos: .userInitiated).async {
            let ver = installer.install(using: helper)
            let success = (ver == PrivilegedHelper.requiredVersion)

            DispatchQueue.main.async {
                self.isInstallingHelper = false
                self.helperVersion = ver
                self.isHelperInstalled = success
                if success {
                    if enableChargeProtection { self.isProtectionEnabled = true }
                    self.checkSMCBypassStatus()
                    self.evaluatePowerManagement()
                    self.syncPollingTimer()
                    self.updateAppNapProtection()
                }
                completion?(success)
            }
        }
    }

    public func removeHelper() {
        guard !isInstallingHelper, !isRemovingHelper, !isDrainingToChargeLimit, !isRestoringChargeLimitAdapter,
              calibrationState == .idle, helper.isBinaryPresent else { return }
        let installer = services.installer
        isRemovingHelper = true
        helperRemovalFailed = false
        helperQueue.async { [weak self] in
            let removed = installer.uninstall()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRemovingHelper = false
                self.helperRemovalFailed = !removed
                if removed {
                    // The uninstall already restored sleep and removed the sudoers rule: mark the helper gone first,
                    // so switching the features off below sends nothing to a helper that no longer exists.
                    self.isLidAwakeActive = false
                    self.isHelperInstalled = false
                    self.helperVersion = 0
                    // Features that need the helper cannot run any more: switch them off instead of leaving them paused.
                    self.setLowChargeHold(false)
                    self.autoReturnAfterGaugeCharge = false
                    self.clearPendingGaugeReturn()
                    self.setLidAwake(false)
                    if !self.followsSystemChargeLimit { self.isProtectionEnabled = false }
                }
            }
        }
    }

    // MARK: - Lid-closed awake mode

    public func setLidAwake(_ enabled: Bool) {
        guard !enabled || isHelperInstalled else { return }
        isLidAwakeEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "lid_awake_enabled")
        lidAwakeFailed = false
        syncLidAwake()
    }

    /// What the helper should be doing now: the user wants it, the power source allows it and the battery is above the floor.
    var lidAwakeWanted: Bool { lidAwakeConditionsMet && !lidAwakeFailed }

    private var lidAwakeConditionsMet: Bool {
        isLidAwakeEnabled && isHelperInstalled && !isRemovingHelper
            // isPowerCableConnected stays true while LeanMac itself cuts the adapter (CHIE) to discharge.
            && (!lidAwakeOnlyOnAdapter || isPowerCableConnected)
            && (!hasBattery || currentLevel > Self.lidAwakeBatteryFloor)
    }

    /// Brings the helper in line with `lidAwakeWanted`. Commands go through `helperQueue`, one at a time.
    func syncLidAwake() {
        guard !lidAwakeCommandInFlight else { return }
        // A refusal only blocks retries while nothing changed: unplugging, a low battery or turning it off clears it.
        if !lidAwakeConditionsMet { lidAwakeFailed = false }
        let wanted = lidAwakeWanted
        if lidAwakeNeedsRestart && isLidAwakeActive {
            sendLidAwake(.lidAwakeOff) { [weak self] _ in self?.lidAwakeNeedsRestart = false }
            return
        }
        lidAwakeNeedsRestart = false
        // Unplugged during a LeanMac discharge: wait until the adapter is restored. Sent earlier, the helper would
        // still see the adapter cut, treat it as a discharge rather than unplugging, and skip the lid-closed sleep.
        // The restore's completion runs evaluatePowerManagement, which comes back here.
        if !wanted && isLidAwakeActive && isLidAwakeEnabled && !isPowerCableConnected
            && (isAdjustingChargeLimit || adapterCommandInFlight || adapterDisabledByApp) {
            return
        }
        if waitsForLidPower() { return }
        guard wanted != isLidAwakeActive, isHelperInstalled else { return }
        sendLidAwake(wanted ? .lidAwakeOn(acOnly: lidAwakeOnlyOnAdapter) : .lidAwakeOff) { [weak self] succeeded in
            guard let self, wanted, !succeeded else { return }
            // Refused (battery floor, unplugged in the meantime) or failed: stop retrying until the user acts again.
            self.lidAwakeFailed = true
        }
    }

    /// True while a power loss is too recent to end the adapter-only mode, or while the mode is being confirmed after
    /// the power came back.
    private func waitsForLidPower() -> Bool {
        let endsOnlyForPower = isLidAwakeActive && isLidAwakeEnabled && lidAwakeOnlyOnAdapter && !isRemovingHelper
            && !isPowerCableConnected && (!hasBattery || currentLevel > Self.lidAwakeBatteryFloor)
        if endsOnlyForPower {
            let now = Date()
            let since = lidPowerLostSince ?? now
            lidPowerLostSince = since
            let remaining = lidPowerLossGrace - now.timeIntervalSince(since)
            guard remaining > 0 else { return false }
            if lidPowerLossCheck == nil {
                // With the popover closed on battery nothing polls, so look again when the grace period ends.
                let work = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.lidPowerLossCheck = nil
                        self.refreshBatteryInfo()
                        self.syncLidAwake()
                    }
                }
                lidPowerLossCheck = work
                DispatchQueue.main.asyncAfter(deadline: .now() + remaining + 0.05, execute: work)
            }
            return true
        }
        guard lidPowerLostSince != nil else { return false }
        lidPowerLostSince = nil
        lidPowerLossCheck?.cancel()
        lidPowerLossCheck = nil
        guard isLidAwakeActive, lidAwakeWanted else { return false }
        // The helper's watchdog polls the power on its own and may have ended the mode during the gap: turn it on again.
        // If that is refused, `syncLidAwake` makes the one regular attempt.
        appLog("Lid awake: power came back, mode kept")
        sendLidAwake(.lidAwakeOn(acOnly: lidAwakeOnlyOnAdapter)) { _ in }
        return true
    }

    private func sendLidAwake(_ command: HelperCommand, then: @escaping (Bool) -> Void) {
        lidAwakeCommandInFlight = true
        let turningOn = command != .lidAwakeOff
        let helper = self.helper
        helperQueue.async { [weak self] in
            let (output, code) = helper.run(command)
            DispatchQueue.main.async {
                guard let self else { return }
                self.lidAwakeCommandInFlight = false
                let succeeded = code == 0
                if turningOn { self.isLidAwakeActive = succeeded } else if succeeded { self.isLidAwakeActive = false }
                // Log every change, not only failures: whether sleep was disabled explains a Mac that stayed up all night.
                let power = "power=\(self.isPluggedIn ? "AC" : "battery") cable=\(self.isPowerCableConnected) level=\(self.currentLevel)%"
                if succeeded {
                    appLog("Lid awake: \(turningOn ? "on" : "off") \(power)")
                } else {
                    appLog("Lid awake: \(command.arguments) failed (\(code)): \(output.prefix(120)) \(power)")
                }
                then(succeeded)
                self.syncLidAwake()
            }
        }
    }
}
