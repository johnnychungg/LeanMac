// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit
import LeanDesignSystem
import LeanDomain

// MARK: - Cleaner tab

public struct CleanerTabView: View {
    @ObservedObject var cleanerManager: SystemCleanerManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var forward = true

    public init(cleanerManager: SystemCleanerManager) {
        self.cleanerManager = cleanerManager
    }

    public var body: some View {
        VStack(spacing: 10) {
            JSegmented(
                items: [tr("Junk"), tr("Uninstall"), tr("Large files")],
                selection: Binding(get: { cleanerManager.selectedSection },
                                   set: { forward = $0 >= cleanerManager.selectedSection; cleanerManager.selectedSection = $0 })
            )
            .padding(.horizontal, 16)

            ZStack {
                Group {
                    switch cleanerManager.selectedSection {
                    case 1: AppUninstallView(manager: cleanerManager)
                    case 2: LargeFilesView(manager: cleanerManager)
                    default: JunkView(manager: cleanerManager)
                    }
                }
                .id(cleanerManager.selectedSection)
                .transition(.slideFade(forward: forward, reduceMotion: reduceMotion))
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.top, 2)
        .onAppear { loadIfNeeded() }
        .onChange(of: cleanerManager.selectedSection) { _, _ in loadIfNeeded() }
    }

    private func loadIfNeeded() {
        switch cleanerManager.selectedSection {
        case 1: cleanerManager.scanInstalledApps()
        case 2: if !cleanerManager.hasScannedLargeFiles { cleanerManager.scanLargeFiles() }
        default: if !cleanerManager.hasScannedJunk { cleanerManager.scanJunk() }
        }
    }
}

// MARK: - Shared components

/// Scrolling list + a fixed action bar at the bottom.
private struct ListWithFooter<Content: View, Footer: View>: View {
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: Bento.gap) { content() }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            footer()
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 18) // clear of the fade above the tab bar
        }
    }
}

private struct Spinner: View {
    var body: some View { ProgressView().controlSize(.small).scaleEffect(0.8) }
}

private func emptyState(icon: String, text: String) -> some View {
    VStack(spacing: 6) {
        LeanIcon(icon, size: 22).foregroundStyle(Pal.ink3)
        Text(text).jFont(13).foregroundStyle(Pal.ink2)
    }
    .frame(maxWidth: .infinity).padding(.vertical, 28)
}

// MARK: - Junk cleaning

private struct JunkView: View {
    @ObservedObject var manager: SystemCleanerManager
    @State private var expanded: Set<String> = []
    @State private var showAll: Set<String> = []

    private let previewCount = 30

    var body: some View {
        ListWithFooter {
            // Overview
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    JTileLabel(tr("Reclaimable"), icon: "sparkles")
                    let size = SystemCleanerManager.formatBytes(manager.totalJunkBytes)
                    JValue(reading: manager.totalJunkSizeIsPartial ? "≥ \(size)" : size, size: 40)
                }
                Spacer()
                if manager.isScanningJunk {
                    HStack(spacing: 6) { Spinner(); Text(tr("Scanning")).jFont(12).foregroundStyle(Pal.ink3) }
                } else {
                    JChip(text: tr("Rescan"), icon: "arrow.clockwise") { manager.scanJunk() }
                }
            }
            .bentoTile()

            if let msg = manager.cleanedMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                    Text(msg).jFont(12)
                    Spacer()
                }
                .foregroundStyle(Pal.ok)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Pal.okBg))
            }

            ForEach(manager.junkCategories.filter { $0.id != "developer" || !$0.children.isEmpty }) { cat in
                categoryCard(cat)
            }
        } footer: {
            Button { manager.cleanSelectedJunk() } label: {
                if manager.isCleaningJunk {
                    HStack(spacing: 6) { Spinner(); Text(tr("Cleaning…")) }
                } else if let trash = manager.selectedEntireTrash, let count = trash.trashItemCount {
                    let size = trash.trashSizeUnavailable ? "" : " · \(trash.sizeFormatted)"
                    Text(tr("Empty Trash") + " · " + tr("\(count) items") + size)
                } else if manager.junkAction == .emptyTrash {
                    Text(tr("Empty Trash") + " · " + tr("\(manager.selectedJunkCount) items") +
                         " · \(SystemCleanerManager.formatBytes(manager.selectedJunkBytes))")
                } else if manager.junkAction == .deleteFromTrash || manager.junkAction == .deletePermanently {
                    Text(tr("Delete permanently") +
                         " · \(manager.selectedJunkCount) · \(SystemCleanerManager.formatBytes(manager.selectedJunkBytes))")
                } else if manager.selectedJunkCount > 0 {
                    Text(tr("Move to Trash") +
                         " · \(manager.selectedJunkCount) · \(SystemCleanerManager.formatBytes(manager.selectedJunkBytes))")
                } else {
                    Text(tr("Select items to clean"))
                }
            }
            .buttonStyle(JButtonStyle())
            .disabled(manager.selectedJunkCount == 0 || manager.isCleaningJunk || manager.isScanningJunk)
        }
    }

    private func checkState(_ cat: JunkCategoryItem) -> JCheck.State {
        if cat.selectedCount == 0 { return .off }
        return cat.selectedCount == cat.selectableCount ? .on : .mixed
    }

    @ViewBuilder private func categoryCard(_ cat: JunkCategoryItem) -> some View {
        let canExpand = cat.trashItemCount == nil && !cat.children.isEmpty
        let isOpen = canExpand && expanded.contains(cat.id)
        let itemCount = cat.trashItemCount ?? cat.children.count
        let heading = HStack(spacing: 8) {
            JIcon(name: cat.icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(cat.localizedTitle).jFont(13, weight: .medium).foregroundStyle(Pal.ink)
                Text(cat.trashAccessUnavailable ? tr("Trash access unavailable")
                     : (itemCount == 0 ? tr("Empty") : tr("\(itemCount) items")))
                    .jFont(12).foregroundStyle(Pal.ink3)
            }
            Spacer(minLength: 4)
            Text(cat.sizeFormatted).jFont(13, weight: .medium).foregroundStyle(Pal.ink)
        }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                JCheck(state: checkState(cat), locked: cat.selectableCount == 0) { manager.toggleJunkCategory(cat.id) }
                    .accessibilityLabel(cat.localizedTitle)
                if canExpand {
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            if isOpen { expanded.remove(cat.id) } else { expanded.insert(cat.id) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            heading
                            Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                                .jFont(11, weight: .medium).foregroundStyle(Pal.ink3)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    heading
                }
            }
            .padding(12)

            // Share of the largest category, so the sizes can be compared at a glance.
            if cat.sizeBytes > 0, let largest = manager.junkCategories.map(\.sizeBytes).max() {
                JBar(Double(cat.sizeBytes) / Double(largest)).padding(.horizontal, 12).padding(.bottom, 12)
            }

            if isOpen {
                let rows = showAll.contains(cat.id) ? cat.children : Array(cat.children.prefix(previewCount))
                VStack(spacing: 0) {
                    ForEach(rows) { item in
                        JDivider()
                        HStack(spacing: 10) {
                            JCheck(state: item.isSelected ? .on : .off, locked: item.isLocked) {
                                manager.toggleJunkItem(category: cat.id, item: item.id)
                            }
                            Text(item.name).jFont(13).foregroundStyle(item.isLocked ? Pal.ink3 : Pal.ink)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            if let reason = item.lockReason ?? item.warning {
                                JChip(text: reason)
                            }
                            Text(item.sizeFormatted).jFont(12).foregroundStyle(Pal.ink2)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                    }
                    if cat.children.count > previewCount && !showAll.contains(cat.id) {
                        JDivider()
                        Button { showAll.insert(cat.id) } label: {
                            Text(tr("Show \(cat.children.count - previewCount) more"))
                                .jFont(12).foregroundStyle(Pal.accent)
                                .frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: Bento.radius, style: .continuous).fill(Pal.card))
    }
}

// MARK: - Uninstall apps

private struct AppUninstallView: View {
    @ObservedObject var manager: SystemCleanerManager

    var body: some View {
        ListWithFooter {
            // Search + sort
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").jFont(12).foregroundStyle(Pal.ink3)
                    TextField(tr("Search apps"), text: $manager.appSearchQuery)
                        .textFieldStyle(.plain).jFont(13).foregroundStyle(Pal.ink)
                    if !manager.appSearchQuery.isEmpty {
                        Button { manager.appSearchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").jFont(12).foregroundStyle(Pal.ink3)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Pal.card))

                JChip(text: tr("Size"), selected: manager.appSort == .size) { manager.appSort = .size }
                JChip(text: tr("Name"), selected: manager.appSort == .name) { manager.appSort = .name }
            }

            if let msg = manager.uninstallMessage {
                HStack(spacing: 6) {
                    LeanIcon("info.circle", size: 16)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(msg).jFont(12).frame(maxWidth: .infinity, alignment: .leading)
                        if !manager.uninstallFailedURLs.isEmpty {
                            JChip(text: tr("Show in Finder"), icon: "folder") {
                                NSWorkspace.shared.activateFileViewerSelecting(manager.uninstallFailedURLs)
                            }
                        }
                    }
                    if !manager.isUninstalling {
                        Button { manager.dismissUninstallMessage() } label: { LeanIcon("xmark", size: 12) }
                            .buttonStyle(.plain)
                            .help(tr("Dismiss"))
                    }
                }
                .foregroundStyle(Pal.accent)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Pal.accentBg))
            }

            if manager.isScanningApps {
                HStack(spacing: 6) { Spinner(); Text(tr("Scanning apps")).jFont(12).foregroundStyle(Pal.ink3) }
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
            } else {
                let apps = manager.filteredApps
                if apps.isEmpty {
                    emptyState(icon: "app.dashed", text: tr("No apps found"))
                }
                ForEach(apps) { app in
                    appCard(app)
                }
            }
        } footer: {
            Button { manager.uninstallSelectedApps() } label: {
                if manager.isUninstalling {
                    HStack(spacing: 6) { Spinner(); Text(tr("Uninstalling…")) }
                } else if !manager.selectedAppIDs.isEmpty && manager.isScanningApps {
                    HStack(spacing: 6) { Spinner(); Text(tr("Finding related files")) }
                } else if !manager.selectedAppIDs.isEmpty {
                    Text(tr("Uninstall \(manager.selectedAppIDs.count) app(s) · \(SystemCleanerManager.formatUninstallSize(manager.selectedAppsBytes))"))
                } else {
                    Text(tr("Select apps to uninstall"))
                }
            }
            .buttonStyle(JButtonStyle())
            .disabled(manager.selectedAppIDs.isEmpty || manager.isScanningApps || manager.isUninstalling)
        }
    }

    @ViewBuilder private func appCard(_ app: InstalledAppItem) -> some View {
        let selected = manager.selectedAppIDs.contains(app.id)
        HStack(spacing: 10) {
            JCheck(state: selected ? .on : .off) { manager.toggleApp(app) }
                .accessibilityLabel(app.name)
            Image(nsImage: IconCache.icon(forFile: app.appURL.path, points: 28))
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).jFont(13, weight: .medium).foregroundStyle(Pal.ink).lineLimit(1)
                Text((app.appURL.path as NSString).abbreviatingWithTildeInPath)
                    .jFont(11).foregroundStyle(Pal.ink3).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Text(app.totalSizeFormatted)
                .jFont(13, weight: .medium).foregroundStyle(Pal.ink)
        }
        .padding(10)
        .contentShape(Rectangle())
        .onTapGesture { manager.toggleApp(app) }
        .background(RoundedRectangle(cornerRadius: Bento.radius, style: .continuous).fill(Pal.card))
        .overlay(RoundedRectangle(cornerRadius: Bento.radius, style: .continuous).stroke(selected ? Pal.graph : Color.clear, lineWidth: 2))
    }
}

// MARK: - Large files

private struct LargeFilesView: View {
    @ObservedObject var manager: SystemCleanerManager

    private let thresholds: [(Int, String)] = [(100, "100 MB"), (200, "200 MB"), (500, "500 MB"), (1024, "1 GB")]

    var body: some View {
        ListWithFooter {
            HStack(spacing: 6) {
                Text(tr("Larger than")).jFont(12).foregroundStyle(Pal.ink3)
                ForEach(thresholds, id: \.0) { t in
                    JChip(text: t.1, selected: manager.largeFileThresholdMB == t.0) {
                        manager.largeFileThresholdMB = t.0
                        manager.scanLargeFiles()
                    }
                }
                Spacer(minLength: 0)
                if manager.isScanningLargeFiles { Spinner() }
            }

            if let msg = manager.largeFileMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                    Text(msg).jFont(12).frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(Pal.ok)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Pal.okBg))
            }

            if manager.largeFiles.isEmpty && !manager.isScanningLargeFiles {
                emptyState(icon: "doc.text.magnifyingglass", text: tr("No files above this size"))
            }

            ForEach(manager.largeFiles) { file in
                fileRow(file)
            }
        } footer: {
            Button { manager.trashSelectedLargeFiles() } label: {
                if !manager.trashingFileIDs.isEmpty {
                    HStack(spacing: 6) { Spinner(); Text(tr("Moving…")) }
                } else if !manager.selectedLargeFileIDs.isEmpty {
                    Text(tr("Move \(manager.selectedLargeFileIDs.count) file(s) to Trash · \(SystemCleanerManager.formatBytes(manager.selectedLargeBytes))"))
                } else {
                    Text(tr("Select files to remove"))
                }
            }
            .buttonStyle(JButtonStyle())
            .disabled(manager.selectedLargeFileIDs.isEmpty || !manager.trashingFileIDs.isEmpty)
        }
    }

    private func fileRow(_ file: LargeFileItem) -> some View {
        let selected = manager.selectedLargeFileIDs.contains(file.id)
        return HStack(spacing: 10) {
            JCheck(state: selected ? .on : .off) { manager.toggleLargeFile(file.id) }
            Image(nsImage: IconCache.icon(forFile: file.url.path, points: 26)).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).jFont(13).foregroundStyle(Pal.ink).lineLimit(1).truncationMode(.middle)
                Text("\(file.folderName) · \(file.relativeDateFormatted)").jFont(11).foregroundStyle(Pal.ink3).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(file.sizeFormatted).jFont(12, weight: .medium).foregroundStyle(Pal.ink)
            Button { manager.revealInFinder(file.url) } label: {
                LeanIcon("folder", size: 12).foregroundStyle(Pal.ink2)
            }
            .buttonStyle(.plain)
            .help(tr("Reveal in Finder"))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Bento.radius, style: .continuous).fill(Pal.card))
        .overlay(RoundedRectangle(cornerRadius: Bento.radius, style: .continuous).stroke(selected ? Pal.graph : Color.clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture { manager.toggleLargeFile(file.id) }
    }
}
