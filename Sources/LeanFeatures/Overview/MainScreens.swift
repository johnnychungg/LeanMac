// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import LeanDesignSystem
import LeanDomain
import LeanPlatform

func groupCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(spacing: 0) { content() }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Bento.radius, style: .continuous).fill(Pal.card))
}

// MARK: - Overview

struct OverviewTabView: View {
    @ObservedObject var displayManager: DisplayManager
    @ObservedObject var permissionsManager: PermissionsManager
    @ObservedObject var batteryManager: BatteryManager
    @ObservedObject var thermalManager: ThermalManager
    @ObservedObject private var monitor = SystemMonitorManager.shared
    @ObservedObject private var caffeine = CaffeinateManager.shared
    @ObservedObject private var shots = ScreenshotManager.shared
    @ObservedObject private var ui = UIState.shared

    private func go(_ tab: Int, sub: Int? = nil) {
        if let sub { ui.hardwareSub = sub }
        UIState.shared.selectedMainTab = tab
    }

    private func pct(_ v: Double) -> String { "\(Int(v.rounded())) %" }
    private func temp(_ v: Double) -> String { v > 0 ? String(format: "%.0f °C", v) : "–" }

    /// A whole tile that opens another screen.
    private func tileButton<C: View>(_ action: @escaping () -> Void, @ViewBuilder _ content: () -> C) -> some View {
        Button(action: action) { content().contentShape(Rectangle()) }
            .buttonStyle(BentoPressStyle())
    }

    private var batteryStatus: String {
        if batteryManager.calibrationState != .idle { return batteryManager.calibrationMessage }
        var parts = [batteryManager.isPowerCableConnected ? tr("Plugged in") : tr("On battery")]
        if batteryManager.isProtectionEnabled && !batteryManager.followsSystemChargeLimit {
            parts.append(tr("Limit \(batteryManager.chargeLimit) %"))
        }
        return parts.joined(separator: " · ")
    }

    private func levelDot(_ level: MonLevel?) -> some View {
        Circle().fill(level?.color ?? Color.clear).frame(width: 7, height: 7)
    }

    private func metricTile(_ title: String, icon: String, tint: Tint, value: String,
                            level: MonLevel?, status: String?) -> some View {
        tileButton({ go(1, sub: 2) }) {
            VStack(alignment: .leading, spacing: 4) {
                JTileLabel(title, icon: icon)
                Spacer(minLength: 0)
                JValue(reading: value, size: 28)
                HStack(spacing: 5) {
                    levelDot(level)
                    JSubtext(status ?? " ")
                }
            }
            .bentoTile(tint)
        }
    }

    var body: some View {
        TabScaffold {
            // Warnings: only shown when something is abnormal
            if thermalManager.thermalLevel == .hot {
                JBanner(icon: "thermometer.high", text: tr("Mac is running hot"), chevron: "chevron.right") { go(1, sub: 2) }
            }
            if batteryManager.isAutoCalibrationEnabled && batteryManager.calibrationState == .idle && batteryManager.daysRemainingUntilCalibration <= 0 {
                JBanner(icon: "calendar.badge.exclamationmark", text: tr("Battery calibration is due"), chevron: "chevron.right") { go(1, sub: 0) }
            }

            let cpuLevel = monitor.cpuSampleAvailable ? MonLevel.percent(monitor.cpuUsagePercent) : nil
            let cpuValue = monitor.cpuSampleAvailable ? "\(Int(monitor.cpuUsagePercent.rounded()))" : "–"
            let ramLabel = monitor.memoryPressurePercentLabel ?? "–"
            let cpu = metricTile("CPU", icon: "cpu", tint: .cpu, value: cpuValue == "–" ? "–" : cpuValue + " %",
                                 level: cpuLevel, status: cpuLevel?.usageLabel)
            let ram = metricTile("RAM", icon: "memorychip", tint: .memory, value: ramLabel,
                                 level: MonLevel.pressure(monitor.memoryPressure), status: monitor.memoryPressure?.displayLabel)

            HStack(alignment: .top, spacing: Bento.gap) {
                if batteryManager.hasBattery {
                    tileButton({ go(1, sub: 0) }) {
                        VStack(alignment: .leading, spacing: 6) {
                            JTileLabel(tr("Battery"), icon: batteryManager.isCharging ? "battery.100.bolt" : "battery.75percent")
                            Spacer(minLength: 0)
                            JValue("\(batteryManager.currentLevel)", unit: "%", size: 54)
                            JBar(Double(batteryManager.currentLevel) / 100)
                            JSubtext(batteryStatus)
                        }
                        .bentoTile(.battery)
                    }
                    VStack(spacing: Bento.gap) { cpu; ram }
                } else {
                    cpu
                    ram
                }
            }
            .frame(height: batteryManager.hasBattery ? 236 : 130)

            let t = thermalManager.displayTemp
            let tLevel = t > 0 ? MonLevel.temp(t) : nil
            tileButton({ go(1, sub: 2) }) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        JTileLabel(tr("Temperature"), icon: "thermometer.medium")
                        JValue(t > 0 ? String(format: "%.0f", t) : "–", unit: t > 0 ? "°C" : "", size: 28)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 5) { levelDot(tLevel); JSubtext(tLevel?.temperatureLabel ?? "–") }
                        JBar(t > 0 ? min(t / 100, 1) : 0).frame(width: 120)
                    }
                }
                .bentoTile(.heat)
            }

            HStack(spacing: Bento.gap) {
                Button {
                    if caffeine.isActive { caffeine.disable() } else { caffeine.enable(duration: .min30) }
                } label: {
                    actionTile(icon: "cup.and.saucer", tint: .cleaner, title: tr("Keep awake"),
                               detail: caffeine.isActive ? tr("\(caffeine.remainingFormatted) left") : tr("Start 30 min"),
                               active: caffeine.isActive)
                }
                .buttonStyle(BentoPressStyle())
                Button { shots.startCapture() } label: {
                    actionTile(icon: "camera.viewfinder", tint: .display, title: tr("Annotated screenshots"),
                               detail: tr("Capture now"), active: false)
                }
                .buttonStyle(BentoPressStyle())
                .disabled(!shots.isScreenshotEnabled)
            }
            .fixedSize(horizontal: false, vertical: true)

            if !displayManager.monitors.isEmpty {
                tileButton({ go(1, sub: 1) }) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            JTileLabel(tr("Displays"), icon: "display")
                            Spacer()
                            Text("\(displayManager.monitors.count)").jNumber(15)
                        }
                        FlowLayout(spacing: 6) {
                            ForEach(displayManager.monitors) { monitor in
                                Text("\(monitor.name) · \(Int((monitor.brightness * 100).rounded())) %")
                                    .jFont(12).lineLimit(1)
                                    .padding(.horizontal, 10).frame(minHeight: 26)
                                    .background(Capsule().fill(Tint.display.foreground.opacity(0.14)))
                            }
                        }
                    }
                    .bentoTile(.display)
                }
            }
        }
        .onAppear { monitor.beginPreview() }
        .onDisappear { monitor.endPreview() }
    }

    private func actionTile(icon: String, tint: Tint, title: String, detail: String, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LeanIcon(icon, size: 22).foregroundStyle(tint.icon)
            Text(title).jFont(13, weight: .semibold).foregroundStyle(Pal.ink).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail).jFont(12).foregroundStyle(Pal.ink3).monospacedDigit()
        }
        .padding(Bento.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Bento.radius, style: .continuous).fill(Pal.card))
        .overlay(RoundedRectangle(cornerRadius: Bento.radius, style: .continuous)
            .stroke(tint.icon, lineWidth: active ? 2 : 0))
        .contentShape(Rectangle())
    }
}

// MARK: - Tools tab

struct ToolsTabView: View {
    @ObservedObject private var snap = WindowSnapManager.shared
    @ObservedObject private var windows = WindowManager.shared
    @ObservedObject private var shots = ScreenshotManager.shared
    @ObservedObject private var finder = FinderCutPasteManager.shared
    @ObservedObject private var shortcuts = ShortcutManager.shared
    @ObservedObject private var caffeine = CaffeinateManager.shared
    @ObservedObject private var ui = UIState.shared
    @ObservedObject private var secureInput = SecureInputWatcher.shared
    @ObservedObject private var startup = LaunchAtLoginManager.shared

    var body: some View {
        TabScaffold(subItems: [tr("Utilities"), tr("Startup"), tr("Processes")],
                    selection: Binding(get: { ui.toolsSub }, set: { ui.toolsSub = $0 })) {
            switch ui.toolsSub {
            case 1: StartupItemsView(leanMacAtLogin: Binding(get: { startup.isEnabled }, set: { startup.setEnabled($0) }))
            case 2: EnergyView()
            default: utilities
            }
        }
        .onAppear { SecureInputWatcher.shared.start() }
        .onDisappear { SecureInputWatcher.shared.stop() }
    }

    @ViewBuilder private var utilities: some View {
            if let holder = secureInput.holder {
                JBanner(icon: "keyboard.badge.ellipsis",
                        text: tr("\(holder.name) is blocking keyboard shortcuts (Secure Input). Quit it to restore them."),
                        actionTitle: tr("Quit")) { secureInput.quitHolder() }
            }
            VStack(alignment: .leading, spacing: 10) {
                JToggleRow(icon: "cup.and.saucer", title: tr("Keep awake"),
                           subtitle: caffeine.isActive && !caffeine.remainingFormatted.isEmpty ? tr("\(caffeine.remainingFormatted) left") : nil,
                           isOn: Binding(get: { caffeine.isActive }, set: { _ in caffeine.toggle() }), tint: .cleaner)
                FlowLayout(spacing: 6) {
                    ForEach(CaffeinateDuration.allCases) { d in
                        JChip(text: d.title, selected: caffeine.selectedDuration == d) { caffeine.setDuration(d) }
                    }
                }
            }
            .jCard()

            Grid(horizontalSpacing: Bento.gap, verticalSpacing: Bento.gap) {
                GridRow {
                    FeatureTile(icon: "rectangle.split.2x1", tint: .cpu, title: tr("Window snapping"), keys: ["⌃", "⌥", "←"],
                                isOn: Binding(get: { snap.isSnapEnabled }, set: { snap.isSnapEnabled = $0 })) { EmptyView() }
                    FeatureTile(icon: "macwindow.on.rectangle", tint: .memory, title: tr("Window switcher"),
                                keys: [shortcuts.primaryTitle(.switchWindows)],
                                isOn: Binding(get: { windows.isAltTabEnabled }, set: { windows.isAltTabEnabled = $0 })) {
                        if windows.isAltTabEnabled {
                            HStack(spacing: 6) {
                                Text(tr("Only windows on current display")).jFont(12).foregroundStyle(Pal.ink3)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 2)
                                JSwitch(isOn: Binding(get: { windows.showOnlyCurrentScreenWindows },
                                                      set: { windows.showOnlyCurrentScreenWindows = $0 }))
                                    .scaleEffect(0.8)
                                    .accessibilityLabel(tr("Only windows on current display"))
                            }
                            if !windows.hasScreenRecording {
                                Text(tr("Screen recording needed for thumbnails")).jFont(12).foregroundStyle(Pal.warn)
                                    .fixedSize(horizontal: false, vertical: true)
                                JChip(text: tr("Grant"), selected: true) { windows.requestScreenRecordingPermission() }
                            }
                        }
                    }
                }
                GridRow {
                    FeatureTile(icon: "camera.viewfinder", tint: .display, title: tr("Annotated screenshots"),
                                keys: [shortcuts.primaryTitle(.screenshot)],
                                isOn: Binding(get: { shots.isScreenshotEnabled }, set: { shots.isScreenshotEnabled = $0 })) {
                        if shots.isScreenshotEnabled {
                            JChip(text: tr("Capture now"), icon: "camera.viewfinder") { shots.startCapture() }
                        }
                    }
                    FeatureTile(icon: "scissors", tint: .heat, title: tr("Finder cut and paste"), keys: ["⌘X", "⌘V"],
                                isOn: Binding(get: { finder.isEnabled }, set: { finder.isEnabled = $0 })) { EmptyView() }
                }
            }

            EffectsCard()
        }
    }

/// A feature you turn on or off, as a tile: icon and switch on top, name, shortcut, then any options.
struct FeatureTile<Extra: View>: View {
    let icon: String
    let tint: Tint
    let title: String
    let keys: [String]
    @Binding var isOn: Bool
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                JIcon(name: icon, tint: tint)
                Spacer(minLength: 4)
                JSwitch(isOn: $isOn).accessibilityLabel(title)
            }
            Text(title).jFont(13, weight: .semibold).foregroundStyle(Pal.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !keys.isEmpty { KeyCaps(keys: keys) }
            extra()
        }
        .padding(Bento.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Bento.radius, style: .continuous).fill(Pal.card))
    }
}

// MARK: - Settings (secondary page opened from the gear)

struct SettingsView: View {
    @ObservedObject var permissionsManager: PermissionsManager
    @ObservedObject var batteryManager: BatteryManager
    @ObservedObject private var ui = UIState.shared
    @ObservedObject private var login = LaunchAtLoginManager.shared
    @ObservedObject private var language = LanguageManager.shared
    @ObservedObject private var appearance = AppearanceManager.shared
    @ObservedObject private var textSize = TextSizeStore.shared
    @ObservedObject private var shortcuts = ShortcutManager.shared
    @ObservedObject private var updates = UpdateManager.shared
    @ObservedObject private var reporter = ErrorReporter.shared
    private enum Detail { case updates, shortcuts, permissions, about, diagnostics }
    @State private var detail: Detail?
    @State private var confirmHelperRemoval = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var detailTitle: String {
        switch detail {
        case .updates: return tr("Updates")
        case .shortcuts: return tr("Shortcuts")
        case .permissions: return tr("Permissions")
        case .diagnostics: return tr("Diagnostics")
        case .about: return tr("About LeanMac")
        case nil: return tr("Settings")
        }
    }

    init(permissionsManager: PermissionsManager, batteryManager: BatteryManager) {
        self.permissionsManager = permissionsManager
        self.batteryManager = batteryManager
        _detail = State(initialValue: UIState.shared.openPermissionDetails ? .permissions : nil)
    }

    private var diagnostics: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let status = { (value: Bool) in value ? tr("Available") : tr("Unavailable") }
        return [
            "LeanMac \(updates.currentVersion) (\(updates.currentBuild))",
            "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            tr("Battery") + " · " + status(batteryManager.hasBattery),
            tr("Accessibility") + " · " + status(permissionsManager.hasAccessibility),
            tr("Screen Recording") + " · " + status(permissionsManager.hasScreenCapture),
            tr("Bluetooth") + " · " + status(permissionsManager.hasBluetooth),
            "SMC · v\(batteryManager.helperVersion) · " + status(batteryManager.isHelperInstalled),
            batteryManager.chargeHistory.last?.status.failed == true ? tr("Charge control failed") : nil
        ].compactMap { $0 }.joined(separator: "\n")
    }

    private func destination(_ title: String, icon: String, value: String? = nil, detail target: Detail) -> some View {
        JNavRow(title, icon: icon, value: value) { detail = target }
    }

    private func section(_ title: String) -> some View {
        Text(title).jFont(12, weight: .medium).foregroundStyle(Pal.ink3)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(jMotion(reduceMotion)) {
                        if detail != nil { detail = nil } else { ui.settingsOpen = false }
                    }
                } label: {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Pal.ink)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Pal.card))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Back"))
                Text(detailTitle).font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(Pal.ink)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 2)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    switch detail {
                    case .updates:
                        UpdateSettingsCard(updates: updates)
                    case .shortcuts:
                        ShortcutMapView(manager: shortcuts)
                    case .permissions:
                        PermissionsStrip(permissionsManager: permissionsManager, alwaysOpen: true)
                    case .diagnostics:
                        if reporter.isAvailableInThisBuild {
                            groupCard {
                                JToggleRow(icon: "ant", title: tr("Send crash and error reports"),
                                           subtitle: tr("Automatic, with personal details removed from the log."),
                                           isOn: $reporter.isAutomaticEnabled)
                                    .padding(.vertical, 8)
                                JDivider(inset: 40)
                                JNavRow(tr("Report a problem…"), icon: "exclamationmark.bubble") { ReportProblemWindow.shared.show() }
                                if reporter.pendingCount > 0 {
                                    Text(tr("\(reporter.pendingCount) reports waiting to be sent"))
                                        .jFont(11).foregroundStyle(Pal.ink3).padding(.bottom, 8)
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            Text(diagnostics).jFont(11, design: .monospaced).textSelection(.enabled)
                            Button(tr("Copy diagnostics")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(diagnostics, forType: .string)
                            }
                        }.jCard()
                    case .about:
                        VStack(spacing: 8) {
                            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 58, height: 58)
                            Text("LeanMac " + updates.currentVersion).jFont(13, weight: .semibold)
                            Text("GPL-3.0").jFont(11)
                            Button(tr("Quit LeanMac")) { NSApp.terminate(nil) }
                        }.frame(maxWidth: .infinity).jCard()
                    case nil:
                        section(tr("General"))
                        groupCard {
                            HStack(spacing: 10) {
                                JIcon(name: "globe")
                                Text(tr("Language")).jFont(13, weight: .medium).foregroundStyle(Pal.ink)
                                Spacer()
                                Menu {
                                    ForEach(AppLanguage.allCases) { option in
                                        Button { language.switchLanguage(to: option) } label: {
                                            if option == language.currentLanguage {
                                                Label(option.displayName, systemImage: "checkmark")
                                            } else { Text(option.displayName) }
                                        }
                                    }
                                } label: {
                                    Text(language.currentLanguage.displayName).jFont(12, weight: .medium).lineLimit(1)
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                                .accessibilityLabel(tr("Language"))
                            }
                            .padding(.vertical, 8)
                            JDivider(inset: 40)
                            HStack(spacing: 10) {
                                JIcon(name: "circle.lefthalf.filled")
                                Text(tr("Appearance")).jFont(13, weight: .medium).foregroundStyle(Pal.ink)
                                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                Spacer(minLength: 4)
                                JSegmented(items: [tr("Auto"), tr("Light"), tr("Dark")],
                                           selection: Binding(get: { appearance.mode }, set: { appearance.mode = $0 }))
                                    .frame(width: 168)
                            }
                            .padding(.vertical, 8)
                            JDivider(inset: 40)
                            HStack(spacing: 10) {
                                JIcon(name: "textformat.size")
                                Text(tr("Text size")).jFont(13, weight: .medium).foregroundStyle(Pal.ink)
                                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                Spacer(minLength: 4)
                                JSegmented(items: [tr("Small"), tr("Default"), tr("Large")],
                                           selection: Binding(get: { TextSize.allCases.firstIndex(of: textSize.size) ?? 1 },
                                                              set: { textSize.size = TextSize.allCases[$0] }))
                                    .frame(width: 168)
                            }
                            .padding(.vertical, 8)
                            JDivider(inset: 40)
                            JToggleRow(icon: "power.circle", title: tr("Launch at login"),
                                       isOn: Binding(get: { login.isEnabled }, set: { login.setEnabled($0) }))
                                .padding(.vertical, 8)
                        }

                        groupCard {
                            destination(tr("Permissions"), icon: "checkmark.shield", detail: .permissions)
                            JDivider(inset: 40)
                            destination(tr("Shortcuts"), icon: "command", detail: .shortcuts)
                            JDivider(inset: 40)
                            destination(tr("Updates"), icon: "arrow.down.circle", value: updates.currentVersion, detail: .updates)
                            JDivider(inset: 40)
                            destination(tr("Diagnostics"), icon: "waveform.path.ecg", detail: .diagnostics)
                            JDivider(inset: 40)
                            if reporter.isAvailableInThisBuild {
                                JNavRow(tr("Report a problem…"), icon: "exclamationmark.bubble") { ReportProblemWindow.shared.show() }
                                JDivider(inset: 40)
                            }
                            destination(tr("About LeanMac"), icon: "info.circle", detail: .about)
                        }

                        section(tr("Advanced"))
                        groupCard {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Helper SMC").jFont(13, weight: .medium).foregroundStyle(Pal.ink)
                                    // No version number: "installed" already means it is the one this app needs.
                                    Text(batteryManager.isHelperInstalled ? tr("Installed")
                                         : (batteryManager.isHelperOutdated ? tr("Update needed") : tr("Not installed")))
                                        .jFont(12).foregroundStyle(Pal.ink3)
                                }
                                Spacer()
                                JChip(text: batteryManager.isInstallingHelper ? tr("Installing…")
                                      : (batteryManager.isHelperInstalled ? tr("Reinstall")
                                         : (batteryManager.isHelperOutdated ? tr("Update") : tr("Install"))),
                                      selected: !batteryManager.isHelperInstalled) {
                                    if !batteryManager.isInstallingHelper { batteryManager.installHelper() }
                                }
                            }
                            .padding(.vertical, 8)
                            if batteryManager.helperVersion > 0 {
                                JDivider()
                                Button(tr("Remove helper"), role: .destructive) { confirmHelperRemoval = true }
                                    .disabled(batteryManager.isRemovingHelper || batteryManager.isInstallingHelper || batteryManager.calibrationState != .idle)
                                    .padding(.vertical, 8)
                                if batteryManager.helperRemovalFailed {
                                    Text(tr("Could not remove the helper")).jFont(11).foregroundStyle(Pal.warn)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
        .padding(.top, 2)
        .confirmationDialog(tr("Remove the charge-control helper?"), isPresented: $confirmHelperRemoval) {
            Button(tr("Remove helper"), role: .destructive) { batteryManager.removeHelper() }
        }
    }
}
