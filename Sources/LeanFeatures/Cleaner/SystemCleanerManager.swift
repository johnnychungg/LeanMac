// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Darwin
import AppKit
import SwiftUI
import Combine
import LeanDomain

// MARK: - Models

/// One cleanable item (an app's cache, a log file, a DerivedData project, ...).
public struct JunkItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public var sizeBytes: Int64
    public var isSelected: Bool
    /// Non-nil = must not be cleaned (managed by macOS or the app is running).
    public let lockReason: String?
    /// Soft warning (still selectable): the app is running, the cache will be recreated.
    public var warning: String? = nil
    public var isLocked: Bool { lockReason != nil }
    public var sizeFormatted: String { SystemCleanerManager.formatBytes(sizeBytes) }
}

public struct JunkCategoryItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let icon: String
    public var sizeBytes: Int64
    public var children: [JunkItem]
    var trashItemCount: Int? = nil
    var trashAccessUnavailable = false
    var trashSizeUnavailable = false
    var trashSizeIsPartial = false

    public var sizeFormatted: String {
        if trashAccessUnavailable { return "–" }
        if trashSizeUnavailable { return "" }
        if trashItemCount != nil {
            let size = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
            return trashSizeIsPartial ? "≥ \(size)" : size
        }
        return SystemCleanerManager.formatBytes(sizeBytes)
    }
    public var selectableCount: Int { children.filter { !$0.isLocked }.count }
    public var selectedCount: Int { children.filter { $0.isSelected && !$0.isLocked }.count }
    public var selectedBytes: Int64 { children.filter { $0.isSelected && !$0.isLocked }.reduce(0) { $0 + $1.sizeBytes } }

    public var localizedTitle: String {
        switch id {
        case "caches": return tr("App caches")
        case "logs": return tr("Logs & crash reports")
        case "trash": return tr("Trash")
        case "developer": return tr("Xcode DerivedData")
        default: return id
        }
    }
}

public struct LeftoverFileItem: Equatable, Sendable {
    public let url: URL
    public let sizeBytes: Int64
}

public struct InstalledAppItem: Identifiable, Equatable, Sendable {
    public var id: String { appURL.standardizedFileURL.path }
    public let name: String
    public let bundleID: String
    public let appURL: URL
    public var appSizeBytes: Int64
    public var leftovers: [LeftoverFileItem] = []

    public var leftoverBytes: Int64 { leftovers.reduce(0) { $0 + $1.sizeBytes } }
    public var totalSizeBytes: Int64 { appSizeBytes + leftoverBytes }
    public var totalSizeFormatted: String { SystemCleanerManager.formatUninstallSize(totalSizeBytes) }

    public static func == (lhs: InstalledAppItem, rhs: InstalledAppItem) -> Bool {
        lhs.id == rhs.id && lhs.appSizeBytes == rhs.appSizeBytes && lhs.leftovers == rhs.leftovers
    }
}

public struct LargeFileItem: Identifiable, Equatable, Sendable {
    public let id: UUID = UUID()
    public let name: String
    public let url: URL
    public let sizeBytes: Int64
    public let modificationDate: Date
    public let kind: String

    public var sizeFormatted: String { SystemCleanerManager.formatBytes(sizeBytes) }

    public var folderName: String { url.deletingLastPathComponent().lastPathComponent }

    public var relativeDateFormatted: String {
        let elapsed = Date().timeIntervalSince(modificationDate)
        if elapsed < 86400 { return tr("Today") }
        if elapsed < 86400 * 30 { let d = Int(elapsed / 86400); return tr("\(d)d ago") }
        if elapsed < 86400 * 365 { let m = Int(elapsed / (86400 * 30)); return tr("\(m)mo ago") }
        let y = Int(elapsed / (86400 * 365)); return tr("\(y)y ago")
    }

    public static func == (lhs: LargeFileItem, rhs: LargeFileItem) -> Bool {
        lhs.id == rhs.id && lhs.sizeBytes == rhs.sizeBytes
    }
}

public enum AppSortOrder: Int, Sendable { case size = 0, name = 1 }

// MARK: - System Cleaner Manager

@MainActor
public class SystemCleanerManager: ObservableObject {
    public static let shared = SystemCleanerManager()

    // Sub-tab: 0 Junk, 1 Uninstall apps, 2 Large files
    @Published public var selectedSection: Int = 0

    // 1. Junk cleaning
    @Published public var junkCategories: [JunkCategoryItem] = []
    @Published public var isScanningJunk: Bool = false
    @Published public var isCleaningJunk: Bool = false
    @Published public var hasScannedJunk: Bool = false
    @Published public var cleanedMessage: String? = nil
    @Published public var lastCleanedTimestamp: Date? = nil

    // 2. Uninstall apps
    @Published public var installedApps: [InstalledAppItem] = []
    @Published public var isScanningApps: Bool = false
    @Published public var appSearchQuery: String = ""
    @Published public var appSort: AppSortOrder = .size
    @Published public var selectedAppIDs: Set<String> = []
    @Published public var isUninstalling: Bool = false
    @Published public var uninstallMessage: String? = nil
    @Published private(set) var uninstallFailedURLs: [URL] = []

    // 3. Large files
    @Published public var largeFiles: [LargeFileItem] = []
    @Published public var isScanningLargeFiles: Bool = false
    @Published public var hasScannedLargeFiles: Bool = false
    @Published public var trashingFileIDs: Set<UUID> = []
    @Published public var selectedLargeFileIDs: Set<UUID> = []
    @Published public var largeFileThresholdMB: Int = 200
    @Published public var largeFileMessage: String? = nil

    public var totalJunkBytes: Int64 { junkCategories.reduce(0) { $0 + $1.sizeBytes } }
    var totalJunkSizeIsPartial: Bool {
        junkCategories.contains { $0.trashSizeIsPartial || $0.trashSizeUnavailable || $0.trashAccessUnavailable }
    }
    public var selectedJunkBytes: Int64 { junkCategories.reduce(0) { $0 + $1.selectedBytes } }
    var selectedEntireTrash: JunkCategoryItem? {
        junkCategories.first { $0.children.contains { $0.id == "trash-all" && $0.isSelected } }
    }

    public var selectedJunkCount: Int { junkCategories.reduce(0) { $0 + $1.selectedCount } }

    public enum JunkAction: Equatable { case none, moveToTrash, emptyTrash, deleteFromTrash, deletePermanently }

    /// Items already in the Trash cannot be "moved to the Trash": all of them empties it, some of them deletes those.
    public var junkAction: JunkAction {
        let selectedByCategory = junkCategories.map { ($0.id, $0.selectedCount, $0.selectableCount) }
        let trash = selectedByCategory.first { $0.0 == "trash" }
        let trashSelected = trash?.1 ?? 0
        let othersSelected = selectedByCategory.filter { $0.0 != "trash" }.reduce(0) { $0 + $1.1 }
        if trashSelected == 0 { return othersSelected > 0 ? .moveToTrash : .none }
        // With the Trash in the selection the whole clean is permanent: nothing is moved to the Trash to stay there.
        if othersSelected > 0 { return .deletePermanently }
        return selectedEntireTrash != nil || trashSelected == trash?.2 ? .emptyTrash : .deleteFromTrash
    }

    public var filteredApps: [InstalledAppItem] {
        let q = appSearchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        var list = q.isEmpty ? installedApps : installedApps.filter { $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
        switch appSort {
        case .size: list.sort { $0.totalSizeBytes > $1.totalSizeBytes }
        case .name: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return list
    }

    public var selectedApps: [InstalledAppItem] { installedApps.filter { selectedAppIDs.contains($0.id) } }
    public var selectedAppsBytes: Int64 { selectedApps.reduce(0) { $0 + $1.totalSizeBytes } }

    public var selectedLargeFiles: [LargeFileItem] { largeFiles.filter { selectedLargeFileIDs.contains($0.id) } }
    public var selectedLargeBytes: Int64 { selectedLargeFiles.reduce(0) { $0 + $1.sizeBytes } }

    private init() {
        junkCategories = ["caches", "logs", "trash", "developer"].map {
            JunkCategoryItem(id: $0, icon: Self.icon(for: $0), sizeBytes: 0, children: [])
        }
    }

    nonisolated private static func icon(for id: String) -> String {
        switch id {
        case "caches": return "internaldrive"
        case "logs": return "doc.text"
        case "trash": return "trash"
        default: return "hammer"
        }
    }

    // MARK: - Utilities

    nonisolated public static func formatBytes(_ bytes: Int64) -> String {
        let b = Double(max(0, bytes))
        if b >= 1024 * 1024 * 1024 { return String(format: "%.2f GB", b / (1024 * 1024 * 1024)) }
        if b >= 1024 * 1024 { return String(format: "%.1f MB", b / (1024 * 1024)) }
        if b >= 1024 { return String(format: "%.0f KB", b / 1024) }
        return "\(bytes) B"
    }

    nonisolated static func formatUninstallSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Walks with fts inside the process. Uninstall shows file sizes, while junk scans estimate occupied space.
    nonisolated private static func directorySize(at path: String, logical: Bool) -> Int64 {
        guard let cpath = strdup(path) else { return 0 }
        defer { free(cpath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cpath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return 0 }
        defer { fts_close(fts) }
        var total: Int64 = 0
        while let entry = fts_read(fts) {
            switch Int32(entry.pointee.fts_info) {
            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                if let st = entry.pointee.fts_statp {
                    total += logical ? Int64(st.pointee.st_size) : Int64(st.pointee.st_blocks) * 512
                }
            case FTS_D where !logical:
                if let st = entry.pointee.fts_statp { total += Int64(st.pointee.st_blocks) * 512 }
            default:
                break
            }
        }
        return total
    }

    nonisolated static func calculateSize(at url: URL, logical: Bool = false) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        }
        return directorySize(at: url.path, logical: logical)
    }

    private func confirm(_ title: String, _ message: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: tr("Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func notify(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private static func runningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
    }

    public func isAppRunning(_ app: InstalledAppItem) -> Bool {
        Self.runningBundleIDs().contains(app.bundleID.lowercased())
    }

    /// Moves to the Trash through Finder; the path is passed via argv so no AppleScript can be injected.
    nonisolated private static func trashViaFinder(_ url: URL) -> Bool {
        let script = "on run argv\n tell application \"Finder\" to delete (POSIX file (item 1 of argv) as alias)\nend run"
        _ = Shell.runner.execute("/usr/bin/osascript", arguments: ["-e", script, url.path], timeout: 60)
        return !FileManager.default.fileExists(atPath: url.path)
    }

    /// Moves to the Trash, never deletes permanently.
    nonisolated private static func trash(_ url: URL) -> Bool {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return true
        } catch {
            return trashViaFinder(url)
        }
    }

    nonisolated private static func displayName(forBundleID bid: String) -> String? {
        guard bid.contains("."),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: - SECTION 1: JUNK CLEANING

    typealias FinderTrashSummary = (count: Int, bytes: Int64?, sizeIsPartial: Bool)

    nonisolated static func parseFinderTrashSummary(_ output: String) -> FinderTrashSummary? {
        let fields = output.split(whereSeparator: \.isNewline)
        guard let countField = fields.first, let count = Int(countField), count >= 0 else { return nil }
        if count == 0 { return (0, 0, false) }
        let bytes = fields.dropFirst().first
            .flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
            .flatMap { $0 >= 0 ? Int64(exactly: $0.rounded(.towardZero)) : nil }
        let sizedCount = fields.dropFirst(2).first.flatMap { Int($0) }
        return (count, bytes, sizedCount.map { $0 != count } ?? false)
    }

    nonisolated static func finderTrashCategory(_ summary: FinderTrashSummary?, at url: URL,
                                               isSelected: Bool) -> JunkCategoryItem {
        var category = JunkCategoryItem(id: "trash", icon: icon(for: "trash"), sizeBytes: summary?.bytes ?? 0, children: [])
        guard let summary else {
            category.trashAccessUnavailable = true
            return category
        }
        category.trashItemCount = summary.count
        category.trashSizeUnavailable = summary.bytes == nil
        category.trashSizeIsPartial = summary.sizeIsPartial
        if summary.count > 0 {
            category.children = [JunkItem(id: "trash-all", name: tr("Entire Trash"), url: url,
                                          sizeBytes: category.sizeBytes, isSelected: isSelected, lockReason: nil)]
        }
        return category
    }

    nonisolated private static func getFinderTrashSummary() -> FinderTrashSummary? {
        let script = """
        tell application "Finder"
            set itemCount to count items of trash
            set totalSize to 0.0
            set sizedCount to 0
            try
                set sList to size of every item of trash
                repeat with s in sList
                    if contents of s is not missing value then
                        set totalSize to totalSize + (contents of s as real)
                        set sizedCount to sizedCount + 1
                    end if
                end repeat
            on error
                -- Keep any sizes Finder supplied before the error.
            end try
            if sizedCount is 0 then return (itemCount as text)
            return (itemCount as text) & linefeed & (totalSize as text) & linefeed & (sizedCount as text)
        end tell
        """
        let result = Shell.runner.execute("/usr/bin/osascript", arguments: ["-e", script], timeout: 30)
        guard result.exitCode == 0 else { return nil }
        return parseFinderTrashSummary(result.output)
    }

    /// Permanently deletes one item, only if it sits directly in one of the given folders (paths ending in "/").
    nonisolated static func deleteDirectChild(_ url: URL, ofAnyOf folders: Set<String>) -> Bool {
        let path = url.standardizedFileURL.path
        guard folders.contains(where: { path.hasPrefix($0) && !path.dropFirst($0.count).isEmpty
                && !path.dropFirst($0.count).contains("/") }) else { return false }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            appLog("SystemCleaner: could not delete an item from the Trash (\((error as NSError).code))")
            return false
        }
    }

    nonisolated private static func emptyTrashViaFinder() -> Bool {
        Shell.runner.execute("/usr/bin/osascript", arguments: ["-e", "tell application \"Finder\" to empty trash"], timeout: 120).exitCode == 0
    }

    /// Scans the children of a folder and computes sizes in parallel.
    nonisolated private static func isOwnedByMacOS(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("com.apple.") || lower == "apple"
    }

    nonisolated private static func scanChildren(of dir: URL, categoryID: String, running: Set<String>, previous: Set<String>) -> [JunkItem] {
        let fm = FileManager.default
        guard let all = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        // Folders owned by macOS cannot be cleaned, so they are neither listed nor counted (and not even measured).
        let urls = categoryID == "developer" ? all : all.filter { !isOwnedByMacOS($0.lastPathComponent) }
        var sizes = [Int64](repeating: 0, count: urls.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            let s = autoreleasepool { calculateSize(at: urls[i]) }
            lock.lock(); sizes[i] = s; lock.unlock()
        }
        var items: [JunkItem] = []
        for (i, url) in urls.enumerated() where sizes[i] > 0 { autoreleasepool {
            let raw = url.lastPathComponent
            let lower = raw.lowercased()
            var name = raw
            var lock: String? = nil
            var warn: String? = nil
            if categoryID == "developer" {
                if let dash = raw.lastIndex(of: "-") { name = String(raw[raw.startIndex..<dash]) }
            } else {
                if let app = displayName(forBundleID: raw) { name = app }
                if isOwnedByMacOS(raw) {
                    lock = tr("macOS")      // unreachable after the filter above; kept as a safety net
                } else if !lower.isEmpty, running.contains(where: { lower == $0 || lower.hasPrefix($0 + ".") }) {
                    warn = tr("Running")
                }
            }
            items.append(JunkItem(id: url.path, name: name, url: url, sizeBytes: sizes[i],
                                  isSelected: lock == nil && previous.contains(url.path), lockReason: lock, warning: warn))
        } }
        items.sort { $0.sizeBytes > $1.sizeBytes }
        return items
    }

    nonisolated static func junkFolders(home: URL) -> [(String, URL)] {
        [("caches", home.appendingPathComponent("Library/Caches")),
         ("logs", home.appendingPathComponent("Library/Logs")),
         ("trash", home.appendingPathComponent(".Trash")),
         ("developer", home.appendingPathComponent("Library/Developer/Xcode/DerivedData"))]
    }

    public func scanJunk() {
        guard !isScanningJunk else { return }
        isScanningJunk = true
        cleanedMessage = nil

        let previous = Set(junkCategories.flatMap { $0.children.filter { $0.isSelected }.map { $0.id } })
        let running = Self.runningBundleIDs()

        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            let dirs = Self.junkFolders(home: home)
            var result: [JunkCategoryItem] = []
            for (id, dir) in dirs {
                let children = Self.scanChildren(of: dir, categoryID: id, running: running, previous: previous)
                if id == "trash" && children.isEmpty {
                    result.append(Self.finderTrashCategory(Self.getFinderTrashSummary(), at: dir,
                                                           isSelected: previous.contains("trash-all")))
                } else {
                    result.append(JunkCategoryItem(id: id, icon: Self.icon(for: id),
                                                   sizeBytes: children.reduce(0) { $0 + $1.sizeBytes }, children: children))
                }
            }
            DispatchQueue.main.async {
                self.junkCategories = result
                self.isScanningJunk = false
                self.hasScannedJunk = true
                malloc_zone_pressure_relief(nil, 0)
                appLog("🧹 SystemCleaner: Scanned \(Self.formatBytes(result.reduce(0) { $0 + $1.sizeBytes })) of junk.")
            }
        }
    }

    public func toggleJunkItem(category: String, item: String) {
        guard let c = junkCategories.firstIndex(where: { $0.id == category }),
              let i = junkCategories[c].children.firstIndex(where: { $0.id == item }),
              !junkCategories[c].children[i].isLocked else { return }
        junkCategories[c].children[i].isSelected.toggle()
    }

    public func toggleJunkCategory(_ category: String) {
        guard let c = junkCategories.firstIndex(where: { $0.id == category }) else { return }
        let allOn = junkCategories[c].selectedCount == junkCategories[c].selectableCount && junkCategories[c].selectableCount > 0
        for i in junkCategories[c].children.indices where !junkCategories[c].children[i].isLocked {
            junkCategories[c].children[i].isSelected = !allOn
        }
    }

    public func cleanSelectedJunk() {
        guard !isCleaningJunk else { return }
        let selected: [(cat: String, item: JunkItem)] = junkCategories.flatMap { cat in
            cat.children.filter { $0.isSelected && !$0.isLocked }.map { (cat.id, $0) }
        }
        guard !selected.isEmpty else { return }
        let total = selected.reduce(0) { $0 + $1.item.sizeBytes }

        let trash = selectedEntireTrash
        let preview = selected.prefix(10).map { entry in
            if let trash {
                return trash.trashSizeUnavailable ? "• \(entry.item.name)" : "• \(entry.item.name) (\(trash.sizeFormatted))"
            }
            return "• \(entry.item.name) (\(entry.item.sizeFormatted))"
        }.joined(separator: "\n")
        let more = selected.count > 10 ? "\n" + tr("… and \(selected.count - 10) more items") : ""
        let action = junkAction
        let permanent = action != .moveToTrash
        let title: String
        switch action {
        case .emptyTrash: title = tr("Empty Trash")
        case .deleteFromTrash: title = tr("Delete \(selected.count) item(s) from the Trash?")
        case .deletePermanently: title = tr("Delete \(selected.count) item(s) permanently?")
        default: title = tr("Move \(selected.count) file(s) to the Trash?")
        }
        let message = permanent
            ? tr("These files are deleted permanently, not moved to the Trash:\n\n\(preview)\(more)")
            : tr("Total \(Self.formatBytes(total)), recoverable from the Trash:\n\n\(preview)\(more)")
        guard confirm(title, message, button: permanent ? tr("Delete") : tr("Move to Trash")) else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let trashFolder = home.appendingPathComponent(".Trash").standardizedFileURL.path + "/"
        // Permanent deletes only touch direct children of the folders the junk scan lists.
        let junkFolders = Set(Self.junkFolders(home: home).map { $0.1.standardizedFileURL.path + "/" })
        let wholeTrash = selectedEntireTrash != nil
            || junkCategories.first { $0.id == "trash" }.map { $0.selectedCount == $0.selectableCount } == true

        isCleaningJunk = true
        cleanedMessage = nil

        DispatchQueue.global(qos: .userInitiated).async {
            var completed = 0
            var bytes: Int64 = 0
            let trashEntries = selected.filter { $0.cat == "trash" }
            let otherEntries = selected.filter { $0.cat != "trash" }
            for entry in otherEntries {
                let success = permanent
                    ? Self.deleteDirectChild(entry.item.url, ofAnyOf: junkFolders)
                    : Self.trash(entry.item.url)
                if success {
                    completed += 1
                    bytes += entry.item.sizeBytes
                }
            }
            // Emptying the whole Trash goes through Finder once (it also covers other volumes' Trash folders).
            if !trashEntries.isEmpty && wholeTrash {
                if Self.emptyTrashViaFinder() {
                    completed += trashEntries.count
                    bytes += trashEntries.reduce(0) { $0 + $1.item.sizeBytes }
                }
            } else {
                for entry in trashEntries where Self.deleteDirectChild(entry.item.url, ofAnyOf: [trashFolder]) {
                    completed += 1
                    bytes += entry.item.sizeBytes
                }
            }
            let completedCount = completed
            let completedBytes = bytes
            if completedCount > 0 { NSSound(named: "Glass")?.play() }
            DispatchQueue.main.async {
                self.isCleaningJunk = false
                self.lastCleanedTimestamp = Date()
                let size = Self.formatBytes(completedBytes)
                let failed = selected.count - completedCount
                switch action {
                case .emptyTrash:
                    self.cleanedMessage = completedCount == 0 ? tr("Could not empty Trash")
                        : (trash?.trashSizeUnavailable == true ? tr("Trash emptied") : tr("Cleaned \(size)"))
                case .deleteFromTrash:
                    self.cleanedMessage = failed > 0 ? tr("Could not delete \(failed) item(s) from the Trash")
                        : tr("Deleted \(completedCount) item(s) from the Trash (\(size))")
                case .deletePermanently:
                    self.cleanedMessage = failed > 0 ? tr("Could not delete \(failed) item(s)")
                        : tr("Deleted \(completedCount) item(s) permanently (\(size))")
                default:
                    self.cleanedMessage = failed > 0 ? tr("Could not move \(failed) file(s)")
                        : tr("Moved \(completedCount) file(s) to the Trash (\(size))")
                }
                if failed == 0 { self.clearLater(\.cleanedMessage) }
                self.scanJunk()
            }
        }
    }

    // MARK: - SECTION 2: GỠ APP

    public func scanInstalledApps() {
        guard !isScanningApps, !isUninstalling else { return }
        isScanningApps = true

        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let appsDirs = [
                URL(fileURLWithPath: "/Applications"),
                fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
            ]
            var urls: [URL] = []
            for dir in appsDirs {
                guard let contents = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                urls += contents.filter { $0.pathExtension == "app" && !$0.path.hasPrefix("/System/") }
            }

            var sizes = [Int64](repeating: 0, count: urls.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: urls.count) { i in
                let s = autoreleasepool { Self.calculateSize(at: urls[i], logical: true) }
                lock.lock(); sizes[i] = s; lock.unlock()
            }

            var list: [InstalledAppItem] = []
            for (i, url) in urls.enumerated() {
                let bundle = Bundle(url: url)
                let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                    ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
                    ?? url.deletingPathExtension().lastPathComponent
                let bid = bundle?.bundleIdentifier ?? "unknown.\(url.deletingPathExtension().lastPathComponent)"
                if bid == "com.apple.finder" || bid == "com.apple.Safari" || bid == "com.apple.SystemPreferences" { continue }
                list.append(InstalledAppItem(name: name, bundleID: bid, appURL: url, appSizeBytes: sizes[i]))
            }
            let scannedApps = Self.addingAppLeftovers(to: list, in: fm.homeDirectoryForCurrentUser.appendingPathComponent("Library"))

            DispatchQueue.main.async {
                self.installedApps = scannedApps
                self.selectedAppIDs.formIntersection(Set(scannedApps.map(\.id)))
                self.isScanningApps = false
                malloc_zone_pressure_relief(nil, 0)
                appLog("📦 AppUninstaller: Found \(scannedApps.count) user applications.")
            }
        }
    }

    /// Clears a result message after a few seconds unless something replaced it in the meantime.
    func clearLater(_ keyPath: ReferenceWritableKeyPath<SystemCleanerManager, String?>, after seconds: TimeInterval = 8) {
        guard let shown = self[keyPath: keyPath] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self[keyPath: keyPath] == shown else { return }
            self[keyPath: keyPath] = nil
        }
    }

    public func dismissUninstallMessage() {
        uninstallMessage = nil
        uninstallFailedURLs = []
    }

    public func toggleApp(_ app: InstalledAppItem) {
        guard !isScanningApps, !isUninstalling,
              let app = installedApps.first(where: { $0.id == app.id }) else { return }
        if !isUninstalling { dismissUninstallMessage() }
        if selectedAppIDs.contains(app.id) {
            selectedAppIDs.remove(app.id)
        } else {
            selectedAppIDs.insert(app.id)
        }
    }

    nonisolated static func matchesBundleID(_ name: String, bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        guard !id.hasPrefix("unknown."), id.contains(".") else { return false }
        let name = name.lowercased()
        // `id.` also covers helper preferences, cookies, ByHost files and updater caches (com.vendor.app.ShipIt).
        // Only for IDs with a vendor and a product part, so com.vendor never claims every com.vendor.* file.
        let isSpecific = id.split(separator: ".").count >= 3
        return name == id || (isSpecific && name.hasPrefix(id + "."))
    }

    /// Dock items left after removing these apps: a pinned app moved to the Trash would stay in the Dock and fail to open.
    nonisolated static func dockAppsKeeping(_ items: [[String: Any]], removing bundleIDs: Set<String>) -> [[String: Any]] {
        items.filter { item in
            guard let tile = item["tile-data"] as? [String: Any],
                  let id = tile["bundle-identifier"] as? String else { return true }
            return !bundleIDs.contains(id.lowercased())
        }
    }

    /// Unpins the apps from the Dock and restarts it so the change shows. Returns whether anything was removed.
    nonisolated static func removeFromDock(bundleIDs: Set<String>) -> Bool {
        let domain = "com.apple.dock" as CFString, key = "persistent-apps" as CFString
        guard !bundleIDs.isEmpty,
              let items = CFPreferencesCopyAppValue(key, domain) as? [[String: Any]] else { return false }
        let kept = dockAppsKeeping(items, removing: bundleIDs)
        guard kept.count < items.count else { return false }
        CFPreferencesSetAppValue(key, kept as CFArray, domain)
        guard CFPreferencesAppSynchronize(domain) else { return false }
        _ = Shell.runner.execute("/usr/bin/killall", arguments: ["Dock"], timeout: 10)
        return true
    }

    nonisolated static func relatedFileMatch(_ name: String, app: InstalledAppItem, otherApps: [InstalledAppItem],
                                            allowsAppName: Bool) -> Bool? {
        let name = name.lowercased()
        let appName = app.name.lowercased()
        let bundleMatch = matchesBundleID(name, bundleID: app.bundleID)
        guard bundleMatch || (allowsAppName && appName.count > 3 && name == appName) else { return nil }
        // A file belongs to the installed app with the most specific bundle ID (com.vendor.app.beta beats com.vendor.app).
        guard !otherApps.contains(where: {
            $0.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame ||
                $0.name.lowercased() == name ||
                ($0.bundleID.count > app.bundleID.count && matchesBundleID(name, bundleID: $0.bundleID))
        }) else { return nil }
        return bundleMatch
    }

    /// "Wireshark_1D63C139-CB2C-53FC-9BA4-48B47205F11E.plist" -> "wireshark".
    nonisolated static func crashReporterAppName(_ fileName: String) -> String? {
        let name = fileName.lowercased()
        guard name.hasSuffix(".plist") else { return nil }
        let stem = name.dropLast(".plist".count)
        guard let underscore = stem.lastIndex(of: "_") else { return nil }
        let uuid = stem[stem.index(after: underscore)...]
        guard UUID(uuidString: String(uuid)) != nil, underscore > stem.startIndex else { return nil }
        return String(stem[..<underscore])
    }

    nonisolated static func addingAppLeftovers(to apps: [InstalledAppItem], in library: URL) -> [InstalledAppItem] {
        guard !apps.isEmpty else { return apps }
        let fm = FileManager.default
        var result = apps
        var appsByName: [String: Set<Int>] = [:]
        var appsByBundleID: [String: Set<Int>] = [:]
        for (index, app) in apps.enumerated() {
            appsByName[app.name.lowercased(), default: []].insert(index)
            appsByBundleID[app.bundleID.lowercased(), default: []].insert(index)
        }

        func assign(_ url: URL, allowsAppName: Bool) -> Bool {
            let name = url.lastPathComponent.lowercased()
            // Candidates: an app with this exact name, or whose bundle ID is the name or one of its dotted prefixes.
            var indexes = appsByName[name] ?? []
            var prefix = ""
            for part in name.split(separator: ".", omittingEmptySubsequences: false) {
                prefix += prefix.isEmpty ? String(part) : "." + part
                indexes.formUnion(appsByBundleID[prefix] ?? [])
            }
            guard !indexes.isEmpty else { return false }
            for index in indexes.sorted() {
                let otherApps = apps.indices.filter { $0 != index }.map { apps[$0] }
                guard let bundleMatch = relatedFileMatch(name, app: apps[index], otherApps: otherApps,
                                                         allowsAppName: allowsAppName),
                      bundleMatch || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                      url.standardizedFileURL.path == url.resolvingSymlinksInPath().standardizedFileURL.path else { continue }
                result[index].leftovers.append(LeftoverFileItem(url: url, sizeBytes: calculateSize(at: url, logical: true)))
                return true
            }
            return false
        }

        // macOS controls access to other apps' containers separately from ordinary Library files.
        let searchDirs = ["Application Support", "Caches", "Preferences", "Preferences/ByHost", "Saved Application State",
                          "Logs", "WebKit", "HTTPStorages"]
        for target in searchDirs { autoreleasepool {
            let directory = library.appendingPathComponent(target)
            let scansSubdirectories = target == "Application Support" || target == "Caches"
            guard let contents = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
            for url in contents {
                guard !assign(url, allowsAppName: scansSubdirectories), scansSubdirectories,
                      (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                      url.standardizedFileURL.path == url.resolvingSymlinksInPath().standardizedFileURL.path,
                      let children = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else { continue }
                for child in children {
                    _ = assign(child, allowsAppName: false)
                }
            }
        } }
        // Cross-platform apps keep their settings in ~/.config/<name> (a folder named exactly like the app).
        let config = library.deletingLastPathComponent().appendingPathComponent(".config")
        for url in (try? fm.contentsOfDirectory(at: config, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] {
            _ = assign(url, allowsAppName: true)
        }
        // Crash reporter state is named <AppName>_<hardware UUID>.plist; only claim it when one app has that name.
        let crashReporter = library.appendingPathComponent("Application Support/CrashReporter")
        for url in (try? fm.contentsOfDirectory(at: crashReporter, includingPropertiesForKeys: nil)) ?? [] {
            guard let appName = crashReporterAppName(url.lastPathComponent),
                  let indexes = appsByName[appName], indexes.count == 1, let index = indexes.first,
                  url.standardizedFileURL.path == url.resolvingSymlinksInPath().standardizedFileURL.path else { continue }
            result[index].leftovers.append(LeftoverFileItem(url: url, sizeBytes: calculateSize(at: url, logical: true)))
        }
        return result
    }

    // Uninstall uses the current user's permissions. A Finder fallback can prompt for elevation.
    nonisolated static func moveUninstallItemToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// The selected apps that are open and must quit before their files move. LeanMac itself is never quit from here.
    nonisolated static func appsToQuit(_ apps: [InstalledAppItem], running: Set<String>,
                                       ownBundleID: String?) -> [InstalledAppItem] {
        let own = ownBundleID?.lowercased()
        return apps.filter { running.contains($0.bundleID.lowercased()) && $0.bundleID.lowercased() != own }
    }

    public func uninstallSelectedApps() {
        guard !isUninstalling else { return }
        let apps = selectedApps
        guard !apps.isEmpty else { return }
        uninstallFailedURLs = []

        // Only the running copy is refused: older LeanMac copies share its bundle ID and can be removed.
        let ownPath = Bundle.main.bundleURL.standardizedFileURL.path
        if apps.contains(where: { $0.appURL.standardizedFileURL.path == ownPath }) {
            uninstallMessage = tr("LeanMac cannot uninstall itself. Quit it and move it to the Trash.")
            return
        }
        if isScanningApps {
            uninstallMessage = tr("Still scanning related files, try again in a moment.")
            return
        }

        let runningApps = Self.appsToQuit(apps, running: Self.runningBundleIDs(), ownBundleID: Bundle.main.bundleIdentifier)
        let leftoverCount = apps.reduce(0) { $0 + $1.leftovers.count }
        let names = apps.prefix(10).map { "• \(($0.appURL.path as NSString).abbreviatingWithTildeInPath) (\($0.totalSizeFormatted))" }.joined(separator: "\n")
        let more = apps.count > 10 ? "\n" + tr("… and \(apps.count - 10) more apps") : ""
        var details = tr("The apps and \(leftoverCount) related item(s) will be moved to the Trash (recoverable):\n\n\(names)\(more)")
            + "\n\n" + tr("Protected app containers are left in place.")
        if !runningApps.isEmpty {
            details += "\n\n" + tr("These apps are open and will be quit first: \(runningApps.map { $0.name }.joined(separator: ", "))")
        }
        guard confirm(tr("Uninstall \(apps.count) app(s)?"), details, button: tr("Move to Trash")) else { return }

        isUninstalling = true
        guard !runningApps.isEmpty else {
            uninstallMessage = nil
            moveAppsToTrash(apps, notQuit: [])
            return
        }
        uninstallMessage = tr("Quitting \(runningApps.map { $0.name }.joined(separator: ", "))…")
        let ids = Set(runningApps.map { $0.bundleID.lowercased() })
        for app in NSWorkspace.shared.runningApplications where ids.contains(app.bundleIdentifier?.lowercased() ?? "") {
            app.terminate()
        }
        waitForQuit(apps, quitting: runningApps, deadline: Date().addingTimeInterval(Self.quitTimeout))
    }

    /// An app with unsaved work can ask the user what to do, so the wait is generous; it is never force-quit.
    static let quitTimeout: TimeInterval = 30

    private func waitForQuit(_ apps: [InstalledAppItem], quitting: [InstalledAppItem], deadline: Date) {
        let running = Self.runningBundleIDs()
        let stillOpen = quitting.filter { running.contains($0.bundleID.lowercased()) }
        guard stillOpen.isEmpty || Date() >= deadline else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.waitForQuit(apps, quitting: quitting, deadline: deadline)
            }
            return
        }
        let blocked = Set(stillOpen.map { $0.id })
        moveAppsToTrash(apps.filter { !blocked.contains($0.id) }, notQuit: stillOpen)
    }

    private func moveAppsToTrash(_ apps: [InstalledAppItem], notQuit: [InstalledAppItem]) {
        DispatchQueue.global(qos: .userInitiated).async {
            var movedBytes: Int64 = 0
            var removedIDs: [String] = []
            var failed: [URL] = []
            func move(_ url: URL) -> Bool {
                guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().standardizedFileURL.path else {
                    failed.append(url)
                    return false
                }
                do {
                    try Self.moveUninstallItemToTrash(url)
                    return true
                } catch {
                    failed.append(url)
                    let reason = error as NSError
                    appLog("AppUninstaller: move failed (\(reason.domain) \(reason.code))")
                    return false
                }
            }

            var removedBundleIDs: Set<String> = []
            for app in apps {
                guard move(app.appURL) else { continue }
                movedBytes += app.appSizeBytes
                removedIDs.append(app.id)
                if !app.bundleID.hasPrefix("unknown.") { removedBundleIDs.insert(app.bundleID.lowercased()) }
                for leftover in app.leftovers where move(leftover.url) {
                    movedBytes += leftover.sizeBytes
                }
            }
            if !removedIDs.isEmpty { NSSound(named: "Trash")?.play() }
            if Self.removeFromDock(bundleIDs: removedBundleIDs) {
                appLog("AppUninstaller: removed \(removedBundleIDs.count) app(s) from the Dock")
            }

            DispatchQueue.main.async {
                self.isUninstalling = false
                self.installedApps.removeAll { removedIDs.contains($0.id) }
                self.selectedAppIDs.subtract(removedIDs)
                self.uninstallFailedURLs = failed
                var messages: [String] = []
                if !removedIDs.isEmpty {
                    messages.append(tr("Moved \(removedIDs.count) app(s) and related files to the Trash (\(Self.formatUninstallSize(movedBytes)))"))
                }
                if !failed.isEmpty {
                    let paths = failed.map { ($0.path as NSString).abbreviatingWithTildeInPath }
                    messages.append(tr("Could not move to the Trash: \(paths.joined(separator: "\n"))"))
                }
                if !notQuit.isEmpty {
                    messages.append(tr("Not uninstalled because they did not quit: \(notQuit.map { $0.name }.joined(separator: ", ")). Save your work, quit them and try again."))
                }
                self.uninstallMessage = messages.joined(separator: "\n\n")
                if failed.isEmpty && notQuit.isEmpty { self.clearLater(\.uninstallMessage) }
                appLog("✨ AppUninstaller: removed \(removedIDs.count), failed \(failed.count)")
            }
        }
    }

    // MARK: - SECTION 3: TỆP LỚN

    public func scanLargeFiles() {
        guard !isScanningLargeFiles else { return }
        isScanningLargeFiles = true
        largeFileMessage = nil

        let thresholdBytes = Int64(largeFileThresholdMB) * 1024 * 1024

        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            let scanDirs = ["Downloads", "Movies", "Documents", "Desktop"].map { home.appendingPathComponent($0) }

            var found: [LargeFileItem] = []
            for dir in scanDirs {
                guard let enumerator = fm.enumerator(
                    at: dir,
                    includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) else { continue }

                // One autoreleasepool per iteration: otherwise the temporary URLs/NSDictionaries of hundreds of thousands of files pile up until the block ends
                var more = true
                while more {
                    autoreleasepool {
                        guard let fileURL = enumerator.nextObject() as? URL else { more = false; return }
                        guard let res = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
                              res.isRegularFile == true, let size = res.fileSize, Int64(size) >= thresholdBytes else { return }
                        let ext = fileURL.pathExtension.uppercased()
                        found.append(LargeFileItem(name: fileURL.lastPathComponent, url: fileURL, sizeBytes: Int64(size),
                                                   modificationDate: res.contentModificationDate ?? Date(),
                                                   kind: ext.isEmpty ? "FILE" : ext))
                    }
                }
            }
            found.sort { $0.sizeBytes > $1.sizeBytes }

            DispatchQueue.main.async {
                self.largeFiles = found
                self.selectedLargeFileIDs = []
                self.isScanningLargeFiles = false
                self.hasScannedLargeFiles = true
                malloc_zone_pressure_relief(nil, 0)
                appLog("📂 LargeFiles: Found \(found.count) large files > \(self.largeFileThresholdMB)MB.")
            }
        }
    }

    public func toggleLargeFile(_ id: UUID) {
        if selectedLargeFileIDs.contains(id) { selectedLargeFileIDs.remove(id) } else { selectedLargeFileIDs.insert(id) }
    }

    /// Runs in the background: trashItem/Finder can wait a long time (iCloud files, permission dialogs), so never block the main thread.
    public func trashSelectedLargeFiles() {
        let items = selectedLargeFiles.filter { !trashingFileIDs.contains($0.id) }
        guard !items.isEmpty else { return }

        let names = items.prefix(10).map { "• \($0.name) (\($0.sizeFormatted))" }.joined(separator: "\n")
        let more = items.count > 10 ? "\n" + tr("… and \(items.count - 10) more files") : ""
        guard confirm(
            tr("Move \(items.count) file(s) to the Trash?"),
            tr("Total \(Self.formatBytes(items.reduce(0) { $0 + $1.sizeBytes })), recoverable from the Trash:\n\n\(names)\(more)"),
            button: tr("Move to Trash")
        ) else { return }

        items.forEach { trashingFileIDs.insert($0.id) }
        largeFileMessage = nil

        DispatchQueue.global(qos: .userInitiated).async {
            var done: [UUID] = []
            var freed: Int64 = 0
            var failed: [String] = []
            for item in items {
                if Self.trash(item.url) {
                    done.append(item.id)
                    freed += item.sizeBytes
                } else {
                    failed.append(item.name)
                    appLog("⚠️ LargeFiles: could not trash \(item.name)")
                }
            }
            NSSound(named: "Pop")?.play()

            DispatchQueue.main.async {
                items.forEach { self.trashingFileIDs.remove($0.id) }
                self.largeFiles.removeAll { done.contains($0.id) }
                self.selectedLargeFileIDs.subtract(done)
                let freedStr = Self.formatBytes(freed)
                self.largeFileMessage = tr("Moved \(done.count) file(s) to the Trash (\(freedStr))")
                self.clearLater(\.largeFileMessage)
                if !failed.isEmpty {
                    self.notify(
                        tr("Could not move \(failed.count) file(s)"),
                        tr("macOS denied LeanMac access to these files (folder permission or iCloud). Reveal them in Finder:\n\n\(failed.prefix(8).joined(separator: "\n"))"))
                }
            }
        }
    }

    /// Releases the scan data (very large lists) when it is no longer needed; skipped while a task is running.
    public func releaseData() {
        guard !isScanningJunk, !isCleaningJunk, !isScanningApps, !isUninstalling,
              !isScanningLargeFiles, trashingFileIDs.isEmpty else { return }
        junkCategories = junkCategories.map { JunkCategoryItem(id: $0.id, icon: $0.icon, sizeBytes: 0, children: []) }
        hasScannedJunk = false
        installedApps = []
        selectedAppIDs = []
        largeFiles = []
        selectedLargeFileIDs = []
        hasScannedLargeFiles = false
        IconCache.removeAll()
        malloc_zone_pressure_relief(nil, 0)
    }

    public func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}


// MARK: - Compact icon cache (bounded count, keeps only bitmaps at the displayed size)

enum IconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 120
        return c
    }()

    @MainActor
    static func icon(forFile path: String, points: CGFloat) -> NSImage {
        let key = "\(path)|\(Int(points))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let source = NSWorkspace.shared.icon(forFile: path)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let px = Int(points * scale)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        let image = NSImage(size: NSSize(width: points, height: points))
        if let rep {
            rep.size = NSSize(width: points, height: points)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            source.draw(in: NSRect(x: 0, y: 0, width: points, height: points), from: .zero, operation: .copy, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        } else {
            return source
        }
        cache.setObject(image, forKey: key)
        return image
    }

    static func removeAll() { cache.removeAllObjects() }
}
