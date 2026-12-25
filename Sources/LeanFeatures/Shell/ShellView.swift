// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit
import LeanDesignSystem
import LeanDomain

// MARK: - Popover size

/// One place for the popover size. The width is fixed; the height shrinks on short screens.
public enum PopoverSize {
    public static let width: CGFloat = 400
    public static let preferredHeight: CGFloat = 720

    /// The height that fits under the menu bar of `screen`, leaving a small margin.
    @MainActor public static func height(for screen: NSScreen?) -> CGFloat {
        let available = (screen ?? NSScreen.main)?.visibleFrame.height ?? preferredHeight
        return max(520, min(preferredHeight, available - 24))
    }
}

// MARK: - Main frame: header + content + floating tab bar in a fixed footer

public struct MainView: View {
    @ObservedObject package var displayManager: DisplayManager
    @ObservedObject package var batteryManager: BatteryManager = BatteryManager.shared
    @ObservedObject package var thermalManager: ThermalManager = ThermalManager.shared
    @ObservedObject package var cleanerManager: SystemCleanerManager = SystemCleanerManager.shared
    @ObservedObject package var languageManager: LanguageManager = LanguageManager.shared
    @ObservedObject package var permissionsManager: PermissionsManager = PermissionsManager.shared
    @ObservedObject package var appearance: AppearanceManager = AppearanceManager.shared
    @ObservedObject package var ui: UIState = UIState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Direction of the last tab change: true when moving right.
    @State private var forward = true
    private let height: CGFloat
    private let season: SeasonalTheme?

    /// The popover builds a new `MainView` each time it opens, so the default `season` follows the date by itself.
    public init(displayManager: DisplayManager, height: CGFloat = PopoverSize.preferredHeight,
                season: SeasonalTheme? = SeasonalTheme.active()) {
        self.season = season
        self.displayManager = displayManager
        self.height = height
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !ui.settingsOpen { HeaderBar(season: season) }

            ZStack {
                if ui.settingsOpen {
                    SettingsView(permissionsManager: permissionsManager, batteryManager: batteryManager)
                        .transition(.slideFade(forward: true, reduceMotion: reduceMotion))
                } else {
                    let tabs = FeatureRegistry.mainTabs
                    let index = min(max(ui.selectedMainTab, 0), tabs.count - 1)
                    tabs[index].makeView(FeatureContext(displayManager: displayManager, batteryManager: batteryManager,
                                                        thermalManager: thermalManager, cleanerManager: cleanerManager,
                                                        permissionsManager: permissionsManager))
                        .id(index)
                        .transition(.slideFade(forward: forward, reduceMotion: reduceMotion))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            // Content fades out just above the footer instead of sliding under it.
            .mask(VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
            })

            if !ui.settingsOpen {
                BentoTabBar(selected: Binding(
                    get: { ui.selectedMainTab },
                    set: { newValue in
                        forward = newValue >= ui.selectedMainTab
                        withAnimation(jMotion(reduceMotion)) { ui.selectedMainTab = newValue }
                    }
                ))
            }
        }
        .id(languageManager.currentLanguage)
        .jTextSizeRoot()
        .preferredColorScheme(appearance.colorScheme)
        .frame(width: PopoverSize.width, height: height)
        .background(AuroraBackground(season: season, scenery: !ui.settingsOpen))
        .tint(Pal.accent)
        .environment(\.season, season)
        .alert(isPresented: Binding<Bool>(
            get: { displayManager.showAlert },
            set: { displayManager.showAlert = $0 }
        )) {
            Alert(
                title: Text(tr("Notice")),
                message: Text(displayManager.alertMessage ?? ""),
                dismissButton: .default(Text(tr("OK")))
            )
        }
    }
}

// MARK: - Transitions

private struct SlideFadeModifier: ViewModifier {
    let offset: CGFloat
    let opacity: Double
    func body(content: Content) -> some View {
        content.offset(x: offset).opacity(opacity)
    }
}

extension AnyTransition {
    /// Content slides in from the side it comes from and fades; with Reduce motion it only fades.
    static func slideFade(forward: Bool, reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .modifier(active: SlideFadeModifier(offset: forward ? 28 : -28, opacity: 0),
                                 identity: SlideFadeModifier(offset: 0, opacity: 1)),
            removal: .modifier(active: SlideFadeModifier(offset: forward ? -28 : 28, opacity: 0),
                               identity: SlideFadeModifier(offset: 0, opacity: 1))
        )
    }
}

// MARK: - Header

struct HeaderBar: View {
    let season: SeasonalTheme?
    @ObservedObject private var appearance = AppearanceManager.shared
    @ObservedObject private var ui = UIState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            // Same colored logo as the menu bar (the L follows the light/dark text color, the leaf stays mint).
            Image(nsImage: LeanLogo.menuBarImage(size: 24, ink: appearance.resolvedScheme == .dark || season == .christmas ? NSColor(white: 0.94, alpha: 1) : NSColor(white: 0.09, alpha: 1)))
                .resizable()
                .frame(width: 26, height: 26)
                .overlay(alignment: .topLeading) {
                    if season == .christmas { SantaHat().frame(width: 17, height: 13).rotationEffect(.degrees(-8)).offset(x: 0, y: -5) }
                }
            Text("LeanMac").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(season == .christmas ? Festive.headerInk : Pal.ink)
                .lineLimit(1).fixedSize()
            UpdateHeaderButton(updates: UpdateManager.shared)

            Spacer(minLength: 4)

            Button {
                withAnimation(jMotion(reduceMotion)) { ui.openPermissionDetails = false; ui.settingsOpen = true }
            } label: {
                LeanIcon("slider.horizontal.3", size: 16)
                    .foregroundStyle(Pal.ink2)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Pal.card))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(tr("Settings"))
            .accessibilityLabel(tr("Settings"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }
}

// MARK: - Tab bar

/// Pill tab bar. The selected tab grows a label and a solid pill slides to it.
struct BentoTabBar: View {
    @Binding var selected: Int
    @Namespace private var pill
    @Environment(\.season) private var season

    private var items: [(String, String)] {
        FeatureRegistry.mainTabs.map { ($0.icon, $0.title()) }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                let isOn = selected == i
                Button { if !isOn { selected = i } } label: {
                    HStack(spacing: 6) {
                        LeanIcon(items[i].0, size: 18)
                        if isOn {
                            Text(items[i].1).jFont(13, weight: .semibold).lineLimit(1).fixedSize()
                                .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .leading)))
                        }
                    }
                    .foregroundStyle(isOn ? (season == .christmas ? Festive.pillInk : Pal.buttonInk) : Pal.ink2)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background {
                        if isOn {
                            PillSurface()
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(items[i].1)
                .accessibilityLabel(items[i].1)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(5)
        .background(
            Capsule(style: .circular).fill(season == .christmas ? Festive.tile : Pal.card)
                .overlay { if season == .christmas { RoundedRectangle(cornerRadius: 24, style: .circular).inset(by: 0.5).stroke(Festive.trim.opacity(0.75), lineWidth: 1) } }
        )
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, 14)
    }
}

/// Shared shell of every tab: a fixed sub-tab bar on top, scrolling content below.
/// Changing the sub-tab slides the content in from the side of the chosen tab.
struct TabScaffold<Content: View>: View {
    var subItems: [String]? = nil
    var selection: Binding<Int>? = nil
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var forward = true

    var body: some View {
        VStack(spacing: 10) {
            if let subItems, let selection {
                JSegmented(items: subItems, selection: Binding(
                    get: { selection.wrappedValue },
                    set: { forward = $0 >= selection.wrappedValue; selection.wrappedValue = $0 }
                ))
                .padding(.horizontal, 16)
            }
            ZStack {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: Bento.gap) { content() }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 20)
                }
                .id(selection?.wrappedValue ?? 0)
                .transition(.slideFade(forward: forward, reduceMotion: reduceMotion))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.top, 2)
    }
}
