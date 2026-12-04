// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import LeanDomain
import LeanDesignSystem

// MARK: - Hardware tab

struct HardwareTabView: View {
    @ObservedObject var batteryManager: BatteryManager
    @ObservedObject var thermalManager: ThermalManager
    @ObservedObject var displayManager: DisplayManager
    @ObservedObject private var ui = UIState.shared

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(Pal.ink3)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
    }

    var body: some View {
        TabScaffold(
            subItems: [tr("Battery"), tr("Displays"), tr("Monitor")],
            selection: $ui.hardwareSub
        ) {
            switch ui.hardwareSub {
            case 1: DisplaysSection(displayManager: displayManager)
            case 2: ThermalView(thermalManager: thermalManager)
            default:
                SMCPowerView(batteryManager: batteryManager)
                if batteryManager.hasBattery {
                    heading(tr("Battery calibration"))
                    CalibrationView(batteryManager: batteryManager)
                }
                heading("Sleep Guard")
                SleepGuardView(batteryManager: batteryManager)
            }
        }
    }
}

// MARK: - Display

struct DisplaysSection: View {
    @ObservedObject var displayManager: DisplayManager

    var body: some View {
        if displayManager.monitors.isEmpty {
            VStack(spacing: 6) {
                LeanIcon("display.trianglebadge.exclamationmark", size: 22).foregroundStyle(Pal.ink3)
                Text(tr("No displays found")).font(.system(size: 13)).foregroundStyle(Pal.ink2)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 24)
        } else {
            JToggleRow(
                icon: "keyboard",
                title: tr("⌘F1 / ⌘F2 adjust display under cursor"),
                isOn: Binding(get: { displayManager.isCursorBased }, set: { displayManager.isCursorBased = $0 })
            )
            .jCard()
            ForEach(displayManager.monitors) { monitor in
                DisplayCard(monitor: monitor, displayManager: displayManager)
            }
            DisplayCheckCard(displayManager: displayManager)
        }
    }
}

// MARK: - SMC power

struct SMCPowerView: View {
    @ObservedObject var batteryManager: BatteryManager
    @State private var historyPage = 0
    private let historyPageSize = 5

    private var lastHistoryPage: Int {
        max(0, batteryManager.chargeHistory.count - 1) / historyPageSize
    }

    private var currentHistoryPage: Int { min(historyPage, lastHistoryPage) }

    private var isLocked: Bool {
        batteryManager.isProtectionEnabled && batteryManager.isBypassActive && batteryManager.isPluggedIn
    }

    private var statusTitle: String {
        if isLocked { return tr("Charge locked at \(batteryManager.chargeLimit) %") }
        if batteryManager.isCharging { return tr("Charging") }
        if batteryManager.isPluggedIn { return tr("Plugged in") }
        return tr("On battery")
    }

    private var statusDetail: String {
        if isLocked { return tr("Running directly from AC") }
        if batteryManager.isCharging { return tr("Charging the battery") }
        if batteryManager.isPluggedIn { return tr("Not charging") }
        return batteryManager.timeRemaining > 0 && batteryManager.timeRemaining < 6000
            ? tr("About \(batteryManager.timeRemaining / 60)h\(batteryManager.timeRemaining % 60)m left")
            : tr("Unplugged")
    }

    var body: some View {
        if !batteryManager.followsSystemChargeLimit && !batteryManager.isHelperInstalled {
            let old = batteryManager.helperVersion > 0 && batteryManager.helperVersion != PrivilegedHelper.requiredVersion
            JBanner(
                icon: "exclamationmark.shield",
                text: old ? tr("SMC Helper update required (v\(PrivilegedHelper.requiredVersion))")
                          : tr("SMC Helper not installed"),
                actionTitle: batteryManager.isInstallingHelper ? tr("Installing…") : (old ? tr("Update") : tr("Install")),
                action: batteryManager.isInstallingHelper ? nil : { batteryManager.installHelper() }
            )
        }

        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Health")).font(.caption).foregroundStyle(Pal.ink2)
                Text("\(batteryManager.healthPercent) %").font(.system(size: 30, weight: .semibold)).monospacedDigit()
            }
            Spacer()
            JTile(label: tr("Cycles"), value: "\(batteryManager.cycleCount)")
            JTile(label: tr("Temp"), value: batteryManager.temperature > 0 ? String(format: "%.0f °C", batteryManager.temperature) : "–")
        }.jCard()

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(statusTitle).font(.headline)
                Spacer()
                Text("\(batteryManager.currentLevel) %").monospacedDigit()
            }
            Text(statusDetail).font(.caption).foregroundStyle(Pal.ink2)
            HStack {
                if batteryManager.adapterWatts > 0 { Text(tr("Adapter") + " · \(batteryManager.adapterWatts) W") }
                Spacer()
                LeanIconLabel(String(format: "%.1f W", abs(batteryManager.wattage)), icon: "waveform.path.ecg")
            }.font(.caption)
        }.jCard()

        ChargeLockCard(batteryManager: batteryManager)

        // Warnings
        VStack(spacing: 0) {
            JToggleRow(icon: "thermometer.sun", title: tr("Alert when battery over 38°C"),
                       isOn: Binding(get: { batteryManager.isTempAlertEnabled }, set: { batteryManager.isTempAlertEnabled = $0 }))
                .padding(.vertical, 8)
            JDivider()
            JToggleRow(icon: "bell.badge", title: tr("Warn under 20% with external display"),
                       isOn: Binding(get: { batteryManager.isSmartAlertsEnabled }, set: { batteryManager.isSmartAlertsEnabled = $0 }))
                .padding(.vertical, 8)
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Pal.card))

        DisclosureGroup(tr("Battery history")) {
            if batteryManager.chargeHistory.isEmpty {
                Text(tr("No readings yet")).foregroundStyle(Pal.ink2)
            }
            ForEach(Array(batteryManager.chargeHistory.reversed()
                .dropFirst(currentHistoryPage * historyPageSize).prefix(historyPageSize))) { entry in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(entry.date, format: .dateTime.month().day().hour().minute())
                        Spacer()
                        Text("\(entry.status.percent) %").monospacedDigit()
                    }
                    HStack {
                        Text(entry.status.pluggedIn ? (entry.status.charging ? tr("Charging") : tr("Not charging")) : tr("On battery"))
                        if let limit = entry.status.limit { Text("· " + tr("Limit \(limit) %")) }
                        if entry.status.failed { LeanIcon("exclamationmark.triangle", size: 16).accessibilityLabel(tr("Charge control failed")) }
                    }.foregroundStyle(Pal.ink2)
                }.font(.caption).padding(.vertical, 4)
            }
            if !batteryManager.chargeHistory.isEmpty {
                HStack {
                    Button(tr("Clear history")) {
                        batteryManager.clearChargeHistory()
                        historyPage = 0
                    }
                    Spacer()
                    if lastHistoryPage > 0 {
                        Button(tr("Newer")) { historyPage = currentHistoryPage - 1 }
                            .disabled(currentHistoryPage == 0)
                        Button(tr("Older")) { historyPage = currentHistoryPage + 1 }
                            .disabled(currentHistoryPage == lastHistoryPage)
                    }
                }.padding(.top, 4)
            }
        }.jCard()
    }
}

// MARK: - Charge lock card (used in Overview and the Battery tab)

struct ChargeLockCard: View {
    @ObservedObject var batteryManager: BatteryManager

    private var limitIndex: Int { [70, 80, 90].firstIndex(of: batteryManager.chargeLimit) ?? 1 }

    var body: some View {
        VStack(spacing: 10) {
            if batteryManager.followsSystemChargeLimit {
                HStack {
                    JIcon(name: "lock")
                    Text(tr("Charge limit")).font(.headline)
                    JInfoButton(text: tr("This is the same limit as System Settings → Battery. It works when LeanMac is closed."))
                    Spacer()
                    Picker(tr("Charge limit"), selection: Binding(
                        get: { batteryManager.systemChargeLimit },
                        set: { if let value = $0 { batteryManager.setSystemChargeLimit(value) } }
                    )) {
                        if batteryManager.systemChargeLimit == nil {
                            Text("–").tag(nil as Int?)
                        }
                        ForEach(BatteryManager.systemChargeLimits, id: \.self) { limit in
                            Text("\(limit) %").tag(Optional(limit))
                        }
                    }.labelsHidden().fixedSize().disabled(batteryManager.isCalibrating)
                }
                if batteryManager.systemChargeLimitChangeFailed {
                    Text(tr("macOS did not apply the charge limit. Check Battery settings."))
                        .font(.caption).foregroundStyle(Pal.warn)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !batteryManager.isCalibrating, let limit = batteryManager.systemChargeLimit,
                   batteryManager.isPluggedIn && batteryManager.currentLevel > limit + 3 {
                    Text(tr("macOS occasionally charges to 100% to keep the battery percentage accurate."))
                        .font(.caption).foregroundStyle(Pal.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if batteryManager.supportsLowChargeHold || batteryManager.isLowChargeHoldEnabled {
                    JDivider()
                    JToggleRow(icon: "battery.75percent", title: tr("Hold around a level"), isOn: Binding(
                        get: { batteryManager.isLowChargeHoldEnabled },
                        set: { batteryManager.setLowChargeHold($0) }
                    ))
                    .disabled(!batteryManager.isLowChargeHoldEnabled &&
                              (!batteryManager.isHelperInstalled || batteryManager.isInstallingHelper))
                    if batteryManager.isLowChargeHoldEnabled {
                        let targets = BatteryManager.lowChargeTargets
                        JSegmented(items: targets.map { "\($0) %" }, selection: Binding(
                            get: { targets.firstIndex(of: batteryManager.lowChargeTarget) ?? targets.count - 1 },
                            set: { batteryManager.setLowChargeTarget(targets[$0]) }
                        ))
                        let band = batteryManager.lowChargeBand
                        Text(tr("Targets \(band.lowerBound)–\(band.upperBound) % while awake. macOS takes over during sleep or when LeanMac quits."))
                            .font(.caption).foregroundStyle(Pal.ink2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(batteryManager.statusMessage)
                            .font(.caption).foregroundStyle(Pal.ink2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !batteryManager.isHelperInstalled && batteryManager.supportsLowChargeHold {
                        Button(tr("Set up charge helper")) { batteryManager.installHelper(enableChargeProtection: false) }
                            .disabled(batteryManager.isInstallingHelper || batteryManager.isRemovingHelper)
                    }
                }
                JDivider()
                JToggleRow(icon: "battery.100percent", title: tr("Return to limit after full charge"),
                           isOn: Binding(get: { batteryManager.autoReturnAfterGaugeCharge },
                                         set: { batteryManager.autoReturnAfterGaugeCharge = $0 }))
                    .disabled(!batteryManager.autoReturnAfterGaugeCharge &&
                              (!batteryManager.isHelperInstalled || batteryManager.isInstallingHelper))
                Text(tr("When macOS finishes a gauge refresh at 100%, LeanMac uses battery power until the limit is reached."))
                    .font(.caption).foregroundStyle(Pal.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !batteryManager.isHelperInstalled {
                    Text(tr("Requires the charge helper."))
                        .font(.caption).foregroundStyle(Pal.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !(batteryManager.supportsLowChargeHold || batteryManager.isLowChargeHoldEnabled) {
                        Button(tr("Set up charge helper")) { batteryManager.installHelper(enableChargeProtection: false) }
                            .disabled(batteryManager.isInstallingHelper || batteryManager.isRemovingHelper)
                    }
                }
            } else {
            JToggleRow(
                icon: "lock",
                title: tr("Charge limit"),
                isOn: Binding(
                    get: { batteryManager.isProtectionEnabled },
                    set: { newVal in
                        if newVal && !batteryManager.isHelperInstalled {
                            batteryManager.isProtectionEnabled = true
                            batteryManager.installHelper { ok in if !ok { batteryManager.isProtectionEnabled = false } }
                        } else {
                            batteryManager.isProtectionEnabled = newVal
                        }
                    }
                ),
                trailing: AnyView(JInfoButton(text: tr("LeanMac uses its helper to manage a 70%, 80%, or 90% limit. Lowering the limit while plugged in uses the battery until it reaches the target. If the Mac cannot hold 70%, LeanMac drains to 70% once. The Mac may then charge to its built-in limit.")))
            )
            if batteryManager.isProtectionEnabled {
                JSegmented(items: ["70 %", "80 %", "90 %"], selection: Binding(
                    get: { limitIndex },
                    set: { idx in
                        let val = [70, 80, 90][idx]
                        if val < 80 && !batteryManager.isHelperInstalled {
                            batteryManager.installHelper { ok in if ok { batteryManager.chargeLimit = val } }
                        } else {
                            batteryManager.chargeLimit = val
                        }
                    }
                ))
                if batteryManager.chargeLimit < 80 || batteryManager.isAdjustingChargeLimit {
                    Text(batteryManager.statusMessage)
                        .font(.caption).foregroundStyle(Pal.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Button { batteryManager.isTopUpActive.toggle() } label: {
                HStack(spacing: 6) {
                    LeanIcon(batteryManager.isTopUpActive ? "xmark.circle" : "bolt.fill", size: 16)
                    Text(batteryManager.isTopUpActive ? tr("Cancel 100%, re-lock") : tr("Temporary 100% top-up"))
                }
            }
            .buttonStyle(JButtonStyle(kind: .ghost))
            }
        }
        .jCard()
    }
}

// MARK: - Sleep Guard

struct SleepGuardView: View {
    @ObservedObject var batteryManager: BatteryManager
    @ObservedObject var permissions: PermissionsManager = PermissionsManager.shared

    private var lidAwakeStatus: String {
        let m = batteryManager
        guard m.isLidAwakeEnabled else { return tr("Off") }
        if m.isLidAwakeActive { return tr("On: the Mac keeps running when you close the lid") }
        if m.lidAwakeFailed { return tr("Could not change the sleep setting") }
        if m.hasBattery && m.currentLevel <= BatteryManager.lidAwakeBatteryFloor { return tr("Paused: battery at 10% or lower") }
        if m.lidAwakeOnlyOnAdapter && !m.isPluggedIn { return tr("Paused on battery power") }
        return tr("Starting…")
    }

    var body: some View {
        if batteryManager.hasBattery || batteryManager.isLidAwakeEnabled {
        VStack(alignment: .leading, spacing: 0) {
            JToggleRow(icon: "laptopcomputer", title: tr("Stay awake with the lid closed"),
                       subtitle: lidAwakeStatus,
                       isOn: Binding(get: { batteryManager.isLidAwakeEnabled }, set: { batteryManager.setLidAwake($0) }),
                       trailing: AnyView(JInfoButton(text: tr("The Mac keeps running with the lid closed, for example with an external display or for downloads, and does not sleep when idle either. It stops at 10% battery, when LeanMac quits or crashes, and when you unplug in adapter-only mode. Do not carry a closed Mac in a bag while this is on: it can overheat."))))
                .disabled(!batteryManager.isLidAwakeEnabled && (!batteryManager.isHelperInstalled || batteryManager.isInstallingHelper))
                .padding(.vertical, 8)
            if batteryManager.isLidAwakeEnabled {
                JDivider()
                JToggleRow(icon: "bolt.batteryblock.fill", title: tr("Only on power adapter"),
                           isOn: Binding(get: { batteryManager.lidAwakeOnlyOnAdapter }, set: { batteryManager.lidAwakeOnlyOnAdapter = $0 }))
                    .padding(.vertical, 8)
            }
            if !batteryManager.isHelperInstalled {
                Text(tr("Requires the charge helper.")).font(.caption).foregroundStyle(Pal.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(tr("Set up charge helper")) { batteryManager.installHelper(enableChargeProtection: false) }
                    .disabled(batteryManager.isInstallingHelper || batteryManager.isRemovingHelper)
                    .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Pal.card))
        }

        VStack(spacing: 0) {
            JToggleRow(icon: "moon.stars", title: tr("Sleep Guard on lid close"),
                       subtitle: tr("Prevents Dark Wake and background heat"),
                       isOn: Binding(get: { batteryManager.isSleepGuardEnabled }, set: { batteryManager.isSleepGuardEnabled = $0 }),
                       trailing: AnyView(JInfoButton(text: tr("Always automatic on lid close/Sleep: LeanMac stops background timers, pauses CPU/RAM/GPU sampling and releases App Nap so it never wakes the Mac; the charge limit is still locked before sleep."))))
                .padding(.vertical, 8)
            if batteryManager.isSleepGuardEnabled {
                JDivider()
                JToggleRow(icon: "wave.3.right", title: tr("Turn off Bluetooth on lid close"),
                           subtitle: tr("Restored on wake"),
                           isOn: Binding(get: { batteryManager.sleepGuardTurnOffBluetooth }, set: { batteryManager.sleepGuardTurnOffBluetooth = $0 }))
                    .padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Pal.card))

        if batteryManager.isSleepGuardEnabled && batteryManager.sleepGuardTurnOffBluetooth && !permissions.hasBluetooth {
            JBanner(icon: "exclamationmark.triangle", text: tr("Bluetooth permission missing"),
                    actionTitle: tr("Grant")) { permissions.openBluetoothSettings() }
        }

        if !batteryManager.lastSleepReport.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Last sleep")).font(.system(size: 13, weight: .medium)).foregroundStyle(Pal.ink)
                Text(batteryManager.lastSleepReport).font(.system(size: 12)).foregroundStyle(Pal.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .jCard()
        }
    }
}

// MARK: - Calibration

struct CalibrationView: View {
    @ObservedObject var batteryManager: BatteryManager

    private func fmt(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "dd/MM/yyyy"; return f.string(from: d)
    }

    var body: some View {
        VStack(spacing: 0) {
            JToggleRow(icon: "calendar.badge.clock", title: tr("Auto-calibrate periodically"),
                       isOn: Binding(get: { batteryManager.isAutoCalibrationEnabled }, set: { batteryManager.isAutoCalibrationEnabled = $0 }))
                .padding(.vertical, 8)
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Pal.card))

        if let error = batteryManager.calibrationError {
            Text(error).font(.caption).foregroundStyle(Pal.warn)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        if batteryManager.isAutoCalibrationEnabled {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("Interval")).font(.system(size: 13, weight: .medium)).foregroundStyle(Pal.ink)
                HStack(spacing: 6) {
                    ForEach([30, 45, 60], id: \.self) { d in
                        JChip(text: tr("\(d) days"), selected: batteryManager.calibrationIntervalDays == d) {
                            batteryManager.calibrationIntervalDays = d
                        }
                    }
                }
                HStack(spacing: 6) {
                    JTile(label: tr("Next"), value: fmt(batteryManager.nextScheduledCalibrationDate))
                    JTile(label: tr("Left"), value: tr("\(batteryManager.daysRemainingUntilCalibration)d"))
                    JTile(label: tr("Last"), value: batteryManager.lastCalibrationDate.map(fmt) ?? "–")
                }
                if !batteryManager.followsSystemChargeLimit {
                    Text(tr("When due: drain to 20% or lower, plug in, LeanMac charges to 100%, rests 15 min then re-locks."))
                        .font(.system(size: 12)).foregroundStyle(Pal.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .jCard()
        }

        if batteryManager.calibrationState == .idle {
            Button { batteryManager.startCalibration() } label: {
                HStack(spacing: 6) { Image(systemName: "play.fill"); Text(tr("Calibrate now")) }
            }
            .buttonStyle(JButtonStyle())
            .disabled(batteryManager.isAdjustingChargeLimit)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(batteryManager.calibrationMessage).font(.system(size: 13, weight: .medium)).foregroundStyle(Pal.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if batteryManager.isCalibrating {
                    Button { batteryManager.cancelCalibration() } label: {
                        Text(batteryManager.followsSystemChargeLimit
                             ? tr("Cancel")
                             : tr("Cancel, back to \(batteryManager.chargeLimit)% lock"))
                    }
                    .buttonStyle(JButtonStyle(kind: .ghost))
                }
            }
            .jCard()
        }
    }
}

// MARK: - System monitoring (CPU / RAM / GPU / Battery / SSD / Network)


enum MonLevel {
    case normal, warn, elevated, danger

    var color: Color {
        switch self {
        case .normal: return Pal.ok
        case .warn: return Pal.warn
        case .elevated: return Pal.orange
        case .danger: return Pal.danger
        }
    }

    static func percent(_ value: Double) -> MonLevel {
        if value >= 90 { return .danger }
        if value >= 80 { return .elevated }
        return value >= 70 ? .warn : .normal
    }

    static func temp(_ value: Double) -> MonLevel {
        if value >= ThermalManager.hotThreshold { return .danger }
        if value >= 75 { return .elevated }
        return value >= ThermalManager.warmThreshold ? .warn : .normal
    }

    static func pressure(_ value: MemoryPressure?) -> MonLevel? {
        switch value {
        case nil: return nil
        case .normal: return .normal
        case .warning: return .warn
        case .critical: return .danger
        }
    }

    var temperatureLabel: String {
        switch self {
        case .normal: return tr("Cool")
        case .warn: return tr("Warm")
        case .elevated: return tr("Very warm")
        case .danger: return tr("Hot")
        }
    }

    var usageLabel: String {
        switch self {
        case .normal: return tr("Normal")
        case .warn: return tr("Moderately high")
        case .elevated: return tr("High")
        case .danger: return tr("Very high")
        }
    }

    static func storage(_ usedPercent: Double) -> MonLevel {
        if usedPercent >= 95 { return .danger }
        if usedPercent >= 90 { return .elevated }
        return usedPercent >= 80 ? .warn : .normal
    }

    var storageLabel: String {
        switch self {
        case .normal: return tr("Space available")
        case .warn: return tr("Low space")
        case .elevated: return tr("Nearly full")
        case .danger: return tr("Critically low space")
        }
    }

    static func charge(_ percent: Int) -> MonLevel {
        if percent <= 10 { return .danger }
        return percent <= 20 ? .warn : .normal
    }
}

private struct FanRow: View {
    let fans: [FanInfo]?
    let isLoaded: Bool

    private var status: String {
        guard isLoaded else { return tr("Checking...") }
        guard let fans else { return tr("Fan speed unavailable") }
        if fans.isEmpty { return tr("No fan") }
        return fans.contains { $0.rpm > 0 } ? tr("Spinning") : tr("Fans stopped")
    }

    private var speed: String {
        guard let fans, !fans.isEmpty else { return "–" }
        let speeds = fans.allSatisfy { $0.rpm == 0 } ? "0" : fans.map { String($0.rpm) }.joined(separator: " / ")
        return speeds + " rpm"
    }

    var body: some View {
        MonRow(icon: "fan", title: tr("Fan"), value: speed, status: status)
            .help(fans?.map { tr("Fan \($0.index + 1): \($0.minRPM)–\($0.maxRPM) rpm") }.joined(separator: "\n") ?? "")
    }
}

/// A reading and its status, with an optional temperature or capacity column.
private struct MonRow: View {
    let icon: String
    let title: String
    let value: String
    var valueLevel: MonLevel?
    var secondary: String?
    var secondaryLevel: MonLevel?
    var status: String?
    var titleHelp: String?
    var secondaryHelp: String?

    var body: some View {
        HStack(spacing: 8) {
            LeanIcon(icon, size: 16).foregroundStyle(Pal.accent).frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Pal.ink)
                    if let titleHelp {
                        JInfoButton(text: titleHelp).accessibilityLabel(tr("Memory pressure"))
                    }
                }
                if let status {
                    Text(status).font(.caption2).foregroundStyle(valueLevel?.color ?? Pal.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Text(value).font(secondary == nil ? .system(size: 12) : .system(size: 14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(value == "–" ? Pal.ink3 : (valueLevel?.color ?? Pal.ink))
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: secondary == nil ? nil : 59, alignment: .trailing)
            if let secondary {
                Text(secondary).font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(secondary == "–" ? Pal.ink3 : (secondaryLevel?.color ?? Pal.ink2))
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .frame(width: 92, alignment: .trailing)
                    .help(secondaryHelp ?? "")
            }
        }
        .padding(.vertical, 3)
        .frame(minHeight: 34)
        .padding(.horizontal, 12)
        .accessibilityElement(children: titleHelp == nil ? .combine : .contain)
    }
}

struct ThermalView: View {
    @ObservedObject var thermalManager: ThermalManager
    @ObservedObject var monitor: SystemMonitorManager = SystemMonitorManager.shared
    @ObservedObject var battery: BatteryManager = BatteryManager.shared

    @State private var browsingSensors = false

    private func t(_ v: Double) -> String { v > 0 ? String(format: "%.0f °C", v) : "–" }
    private func pct(_ v: Double) -> String { "\(Int(v.rounded())) %" }

    private func batteryStatus(_ level: MonLevel) -> String {
        if level == .danger { return tr("Very low charge") }
        if level == .warn { return tr("Low charge") }
        if battery.isCharging { return tr("Charging") }
        return battery.isPluggedIn ? tr("Plugged in") : tr("On battery")
    }

    private var diskInfo: (used: Double, total: Double)? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = v.volumeTotalCapacity, let free = v.volumeAvailableCapacityForImportantUsage, total > 0 else { return nil }
        let tt = Double(total), f = Double(free)
        return (tt - f, tt)
    }

    var body: some View {
        Color.clear.frame(height: 0)
            .onAppear { monitor.beginPreview() }
            .onDisappear { monitor.endPreview() }

        if browsingSensors {
            SensorBrowser(readings: thermalManager.detailedSensors) { browsingSensors = false }
        } else {
            monitorContent
        }
    }

    private func menuBarToggle(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 8) {
                LeanIcon(icon, size: 16).foregroundStyle(Pal.accent).frame(width: 18)
                Text(title)
                Spacer(minLength: 8)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .frame(minHeight: 32)
    }

    @ViewBuilder private var monitorContent: some View {
        // Machine overview (one line)
        HStack(spacing: 8) {
            LeanIcon("laptopcomputer", size: 13).foregroundStyle(Pal.accent)
            Text(thermalManager.machineModelName).font(.system(size: 13, weight: .medium)).foregroundStyle(Pal.ink).lineLimit(1)
            Spacer()
            let temperature = thermalManager.displayTemp
            let level = thermalManager.isThrottling ? MonLevel.danger : MonLevel.temp(temperature)
            Text(thermalManager.isThrottling ? tr("Throttled") : (temperature > 0 ? level.temperatureLabel : "–"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(temperature > 0 || thermalManager.isThrottling ? level.color : Pal.ink3)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Pal.card))

        let cpuLevel = monitor.cpuSampleAvailable ? MonLevel.percent(monitor.cpuUsagePercent) : nil
        let gpuLevel = monitor.gpuSampleAvailable ? MonLevel.percent(monitor.gpuUsagePercent) : nil
        let memoryLevel = MonLevel.pressure(monitor.memoryPressure)
        let memoryTemperature = thermalManager.memoryTemperature
        let memoryUsage = monitor.memoryStats?.summary
        let batteryLevel = battery.hasBattery ? MonLevel.charge(battery.currentLevel) : nil
        VStack(spacing: 0) {
            MonRow(icon: "cpu", title: "CPU", value: monitor.cpuSampleAvailable ? pct(monitor.cpuUsagePercent) : "–", valueLevel: cpuLevel,
                   secondary: t(thermalManager.cpuAvgTemp), secondaryLevel: MonLevel.temp(thermalManager.cpuAvgTemp),
                   status: cpuLevel?.usageLabel)
            JDivider().padding(.leading, 38)
            MonRow(icon: "memorychip", title: "RAM", value: monitor.memoryPressurePercentLabel ?? "–",
                   valueLevel: memoryLevel, secondary: memoryTemperature.map(t) ?? memoryUsage ?? "–",
                   secondaryLevel: memoryTemperature.map(MonLevel.temp) ?? memoryLevel, status: monitor.memoryPressure?.displayLabel,
                   titleHelp: MemoryPressure.percentageHelp,
                   secondaryHelp: memoryTemperature == nil && memoryUsage == nil ? tr("RAM temperature sensor unavailable.") : nil)
            JDivider().padding(.leading, 38)
            MonRow(icon: "leanmac.graphics", title: "GPU", value: monitor.gpuSampleAvailable ? pct(monitor.gpuUsagePercent) : "–",
                   valueLevel: gpuLevel, secondary: t(thermalManager.gpuAvgTemp),
                   secondaryLevel: MonLevel.temp(thermalManager.gpuAvgTemp), status: gpuLevel?.usageLabel)
            JDivider().padding(.leading, 38)
            MonRow(icon: battery.isCharging ? "battery.100.bolt" : "battery.100", title: tr("Battery"),
                   value: battery.hasBattery ? "\(battery.currentLevel) %" : "–", valueLevel: batteryLevel,
                   secondary: battery.hasBattery ? t(thermalManager.batteryTemp) : "–",
                   secondaryLevel: MonLevel.temp(thermalManager.batteryTemp),
                   status: batteryLevel.map(batteryStatus) ?? tr("No battery"))
            if let d = diskInfo {
                JDivider().padding(.leading, 38)
                let usedPercent = d.used / d.total * 100
                let level = MonLevel.storage(usedPercent)
                MonRow(icon: "internaldrive", title: "SSD", value: pct(usedPercent), valueLevel: level,
                       secondary: String(format: "%.0f / %.0f GB", d.used / 1e9, d.total / 1e9),
                       secondaryLevel: level, status: level.storageLabel)
            }
            JDivider().padding(.leading, 38)
            FanRow(fans: thermalManager.fans, isLoaded: thermalManager.fansRead)
            JDivider().padding(.leading, 38)
            MonRow(icon: "arrow.up.arrow.down", title: tr("Network"),
                   value: "↓ \(NetRate.format(monitor.netDownBps))   ↑ \(NetRate.format(monitor.netUpBps))")
        }
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Pal.card))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

        DisclosureGroup {
            JSegmented(items: [tr("Icon only"), tr("Compact"), tr("Custom")], selection: Binding(
                get: { monitor.menuBarPreset.rawValue },
                set: { monitor.menuBarPreset = SystemMonitorManager.MenuBarPreset(rawValue: $0) ?? .custom }
            )).padding(.top, 6)
            if monitor.menuBarPreset == .custom {
            VStack(spacing: 0) {
                menuBarToggle("CPU", icon: "cpu", isOn: $monitor.showCPUMenuBar)
                JDivider()
                menuBarToggle("RAM", icon: "memorychip", isOn: $monitor.showRAMMenuBar)
                    .help(MemoryPressure.percentageHelp)
                if monitor.hasGPU {
                    JDivider()
                    menuBarToggle("GPU", icon: "leanmac.graphics", isOn: $monitor.showGPUMenuBar)
                }
                JDivider()
                menuBarToggle(tr("Temperature"), icon: "thermometer.medium", isOn: $thermalManager.showMenuBarMetrics)
                JDivider()
                menuBarToggle(tr("Network"), icon: "arrow.up.arrow.down", isOn: $monitor.showNetMenuBar)
            }.padding(.top, 6)
            }
        } label: {
            Text(tr("Menu bar items")).font(.system(size: 13, weight: .medium))
        }.jCard()

        // Hot spots and sensor details
        if thermalManager.hotspotTemp > 0 {
            HStack {
                Text(tr("Hottest spot")).font(.system(size: 12)).foregroundStyle(Pal.ink2)
                Spacer()
                Text(t(thermalManager.hotspotTemp)).font(.system(size: 12, weight: .medium)).foregroundStyle(MonLevel.temp(thermalManager.hotspotTemp).color)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Pal.card))
        }

        if !thermalManager.detailedSensors.isEmpty {
            VStack(spacing: 0) {
                Button { withAnimation(.easeOut(duration: 0.15)) { thermalManager.isDetailExpanded.toggle() } } label: {
                    HStack {
                        LeanIconLabel(tr("Temperature sensors"), icon: "thermometer.medium")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Pal.ink)
                        Spacer()
                        Text("\(thermalManager.detailedSensors.count)").font(.caption).foregroundStyle(Pal.ink2)
                        Image(systemName: thermalManager.isDetailExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Pal.ink3)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if thermalManager.isDetailExpanded {
                    VStack(spacing: 0) {
                        ForEach(thermalManager.detailedSensors.prefix(3)) { s in
                            JDivider().padding(.top, 6)
                            SensorValueRow(reading: s)
                        }
                        if thermalManager.detailedSensors.count > 3 {
                            Button(tr("View all sensors")) { browsingSensors = true }
                                .buttonStyle(.link)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .jCard()
        }
    }
}
