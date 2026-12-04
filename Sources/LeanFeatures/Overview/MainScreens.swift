// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import LeanDesignSystem
import LeanDomain
import LeanPlatform

func groupCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(spacing: 0) { content() }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Pal.card))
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

    /// Clickable card: content + a small arrow in the corner.
    private func linkCard<C: View>(_ action: @escaping () -> Void, @ViewBuilder _ content: () -> C) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                content()
                Image(systemName: "chevron.right").jFont(11, weight: .medium).foregroundStyle(Pal.ink3)
            }
            .contentShape(Rectangle())
            .jCard()
        }
        .buttonStyle(.plain)
    }

    private func metric(_ title: String, _ value: String, _ level: MonLevel?, status: String?,
                        titleHelp: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title).foregroundStyle(Pal.ink2)
                if let titleHelp {
                    JInfoButton(text: titleHelp).accessibilityLabel(tr("Memory pressure"))
                }
            }
            Text(value).jFont(13, weight: .semibold).monospacedDigit()
            if let status { Text(status).foregroundStyle(level?.color ?? Pal.ink2) }
        }
        .jFont(11).foregroundStyle(value == "–" ? Pal.ink3 : (level?.color ?? Pal.ink2))
        .frame(maxWidth: .infinity, alignment: .leading)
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

            if batteryManager.hasBattery {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        LeanIconLabel(tr("Battery"), icon: "battery.75percent")
                        Spacer()
                        Text(batteryManager.isPowerCableConnected ? tr("Plugged in") : tr("On battery"))
                    }.jFont(11)
                    HStack(alignment: .firstTextBaseline) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(batteryManager.currentLevel)").jFont(36, weight: .semibold)
                            Text("%").jFont(15, weight: .semibold)
                        }.monospacedDigit()
                        Spacer()
                        if batteryManager.isPluggedIn || batteryManager.isAdjustingChargeLimit || batteryManager.calibrationState != .idle {
                            Text(batteryManager.calibrationState == .idle ? batteryManager.statusMessage : batteryManager.calibrationMessage)
                                .jFont(11).multilineTextAlignment(.trailing)
                        }
                    }
                    ProgressView(value: Double(batteryManager.currentLevel), total: 100).tint(Pal.accent)
                    HStack {
                        if !batteryManager.followsSystemChargeLimit {
                            Button(batteryManager.isTopUpActive ? tr("Cancel top-up") : tr("Charge to 100 %")) {
                                batteryManager.isTopUpActive.toggle()
                            }.buttonStyle(.borderedProminent).tint(Pal.accent)
                                .disabled(!batteryManager.isHelperInstalled || !batteryManager.isProtectionEnabled || batteryManager.calibrationState != .idle)
                        }
                        Spacer()
                        Button(tr("Battery details")) { go(1, sub: 0) }
                    }.controlSize(.small)
                }
                .foregroundStyle(Pal.ink).padding(12)
                .background(LinearGradient(colors: [Pal.heroStart, Pal.heroEnd], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 12))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Quick actions")).jFont(13, weight: .semibold)
                HStack {
                    LeanIconLabel(tr("Keep awake"), icon: "cup.and.saucer")
                    Spacer()
                    if caffeine.isActive { Text(caffeine.remainingFormatted).jFont(11) }
                    Button(caffeine.isActive ? tr("Stop") : tr("Start 30 min")) {
                        if caffeine.isActive { caffeine.disable() } else { caffeine.enable(duration: .min30) }
                    }
                }
                JDivider()
                HStack {
                    LeanIconLabel(tr("Annotated screenshots"), icon: "camera.viewfinder")
                    Spacer()
                    Button(tr("Capture now")) { shots.startCapture() }.disabled(!shots.isScreenshotEnabled)
                }
            }.controlSize(.small).jCard()

            VStack(alignment: .leading, spacing: 6) {
                Button { go(1, sub: 2) } label: {
                    HStack {
                        Text(tr("Monitor")).jFont(13, weight: .semibold)
                        Spacer()
                        Image(systemName: "chevron.right").jFont(11, weight: .medium).foregroundStyle(Pal.ink3)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                HStack(alignment: .top) {
                    let cpuLevel = monitor.cpuSampleAvailable ? MonLevel.percent(monitor.cpuUsagePercent) : nil
                    let temperatureLevel = thermalManager.displayTemp > 0 ? MonLevel.temp(thermalManager.displayTemp) : nil
                    metric("CPU", monitor.cpuSampleAvailable ? pct(monitor.cpuUsagePercent) : "–", cpuLevel, status: cpuLevel?.usageLabel)
                    metric("RAM", monitor.memoryPressurePercentLabel ?? "–", MonLevel.pressure(monitor.memoryPressure),
                           status: monitor.memoryPressure?.displayLabel, titleHelp: MemoryPressure.percentageHelp)
                    metric(tr("Temperature"), temp(thermalManager.displayTemp), temperatureLevel, status: temperatureLevel?.temperatureLabel)
                }
            }.jCard().onAppear { monitor.beginPreview() }.onDisappear { monitor.endPreview() }

            if !displayManager.monitors.isEmpty {
                linkCard({ go(1, sub: 1) }) {
                    LeanIconLabel(tr("Displays"), icon: "display")
                    Spacer()
                    Text("\(displayManager.monitors.count)").monospacedDigit()
                }
            }
        }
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
                           isOn: Binding(get: { caffeine.isActive }, set: { _ in caffeine.toggle() }))
                HStack(spacing: 6) {
                    ForEach(CaffeinateDuration.allCases) { d in
                        JChip(text: d.title, selected: caffeine.selectedDuration == d) { caffeine.setDuration(d) }
                    }
                }
            }
            .jCard()

            EffectsCard()

            groupCard {
                JToggleRow(icon: "rectangle.split.2x1", title: tr("Window snapping"),
                           isOn: Binding(get: { snap.isSnapEnabled }, set: { snap.isSnapEnabled = $0 }),
                           trailing: AnyView(KeyCaps(keys: ["⌃", "⌥", "←"])))
                    .padding(.vertical, 8)
                JDivider()
                JToggleRow(icon: "macwindow.on.rectangle", title: tr("Window switcher"),
                           isOn: Binding(get: { windows.isAltTabEnabled }, set: { windows.isAltTabEnabled = $0 }),
                           trailing: AnyView(KeyCaps(keys: [shortcuts.primaryTitle(.switchWindows)])))
                    .padding(.vertical, 8)
                if windows.isAltTabEnabled {
                    JDivider()
                    JToggleRow(icon: "display", title: tr("Only windows on current display"),
                               isOn: Binding(get: { windows.showOnlyCurrentScreenWindows }, set: { windows.showOnlyCurrentScreenWindows = $0 }))
                        .padding(.vertical, 8)
                        .padding(.leading, 22)
                    if !windows.hasScreenRecording {
                        JDivider()
                        HStack {
                            Text(tr("Screen recording needed for thumbnails"))
                                .jFont(12).foregroundStyle(Pal.warn)
                            Spacer()
                            JChip(text: tr("Grant"), selected: true) { windows.requestScreenRecordingPermission() }
                        }
                        .padding(.vertical, 8)
                    }
                }
            }

            groupCard {
                JToggleRow(icon: "camera.viewfinder", title: tr("Annotated screenshots"),
                           isOn: Binding(get: { shots.isScreenshotEnabled }, set: { shots.isScreenshotEnabled = $0 }),
                           trailing: AnyView(KeyCaps(keys: [shortcuts.primaryTitle(.screenshot)])))
                    .padding(.vertical, 8)
                if shots.isScreenshotEnabled {
                    Button { shots.startCapture() } label: {
                        HStack(spacing: 6) { LeanIcon("camera.viewfinder", size: 16); Text(tr("Capture now")) }
                    }
                    .buttonStyle(JButtonStyle(kind: .ghost))
                }
                JDivider()
                JToggleRow(icon: "scissors", title: tr("Finder cut and paste"),
                           isOn: Binding(get: { finder.isEnabled }, set: { finder.isEnabled = $0 }),
                           trailing: AnyView(KeyCaps(keys: ["⌘X", "⌘V"])))
                    .padding(.vertical, 8)
            }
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
    private enum Detail { case updates, shortcuts, permissions, about, diagnostics }
    @State private var detail: Detail?
    @State private var confirmHelperRemoval = false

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

    private func destination(_ title: String, icon: String, detail target: Detail) -> some View {
        Button { detail = target } label: {
            HStack {
                LeanIconLabel(title, icon: icon)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Pal.ink3)
            }.padding(.vertical, 8).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func section(_ title: String) -> some View {
        Text(title).jFont(12, weight: .medium).foregroundStyle(Pal.ink3)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Button { if detail != nil { detail = nil } else { ui.settingsOpen = false } } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").jFont(12, weight: .semibold)
                        Text(tr("Back")).jFont(13)
                    }
                    .foregroundStyle(Pal.accent)
                }
                .buttonStyle(.plain)
                Spacer()
                Text(tr("Settings")).jFont(14, weight: .medium).foregroundStyle(Pal.ink)
                Spacer()
                Color.clear.frame(width: 56, height: 1)
            }
            .padding(.horizontal, 14)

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
                            JDivider()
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
                            JDivider()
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
                            JDivider()
                            JToggleRow(icon: "power.circle", title: tr("Launch at login"),
                                       isOn: Binding(get: { login.isEnabled }, set: { login.setEnabled($0) }))
                                .padding(.vertical, 8)
                        }

                        groupCard {
                            destination(tr("Permissions"), icon: "checkmark.shield", detail: .permissions)
                            JDivider()
                            destination(tr("Shortcuts"), icon: "command", detail: .shortcuts)
                            JDivider()
                            destination(tr("Updates"), icon: "arrow.down.circle", detail: .updates)
                            JDivider()
                            destination(tr("Diagnostics"), icon: "waveform.path.ecg", detail: .diagnostics)
                            JDivider()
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
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
        }
        .padding(.top, 2)
        .confirmationDialog(tr("Remove the charge-control helper?"), isPresented: $confirmHelperRemoval) {
            Button(tr("Remove helper"), role: .destructive) { batteryManager.removeHelper() }
        }
    }
}
