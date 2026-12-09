// SPDX-License-Identifier: GPL-3.0-only
import Testing
import Foundation
import LeanDomain
@testable import LeanFeatures

struct CleanerAndMonitorTests {
    @Test func uninstallMoveReportsFailureForMissingItem() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(throws: (any Error).self) {
            try SystemCleanerManager.moveUninstallItemToTrash(missing)
        }
    }

    @Test func uninstallQuitsOnlyOpenAppsAndNeverLeanMac() {
        func app(_ id: String) -> InstalledAppItem {
            InstalledAppItem(name: id, bundleID: id, appURL: URL(fileURLWithPath: "/Applications/\(id).app"), appSizeBytes: 0)
        }
        let apps = [app("com.example.Open"), app("com.example.closed"), app("com.local.jmac")]
        let quit = SystemCleanerManager.appsToQuit(apps, running: ["com.example.open", "com.local.jmac"],
                                                   ownBundleID: "com.local.jmac")
        #expect(quit.map(\.bundleID) == ["com.example.Open"])
    }

    @Test func uninstallScanIncludesRelatedFilesBeforeSelection() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
        let bundle = root.appendingPathComponent("Example.app", isDirectory: true)
        try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data(count: 12_100).write(to: bundle.appendingPathComponent("AppBinary"))
        let library = root.appendingPathComponent("Library")
        let preferencesDir = library.appendingPathComponent("Preferences")
        try fm.createDirectory(at: preferencesDir, withIntermediateDirectories: true)
        let preferences = preferencesDir.appendingPathComponent("com.example.app.plist")
        try Data(count: 953).write(to: preferences)
        let support = library.appendingPathComponent("Application Support")
        for folder in ["Containers", "Group Containers"] {
            let container = library.appendingPathComponent(folder).appendingPathComponent("com.example.app")
            try fm.createDirectory(at: container, withIntermediateDirectories: true)
            try Data(count: 3_000).write(to: container.appendingPathComponent("ProtectedData"))
        }
        let appData = support.appendingPathComponent("Example")
        let vendorData = support.appendingPathComponent("Vendor")
        try fm.createDirectory(at: appData, withIntermediateDirectories: true)
        try fm.createDirectory(at: vendorData, withIntermediateDirectories: true)
        try Data(count: 247).write(to: appData.appendingPathComponent("com.example.app"))
        try Data(count: 100).write(to: vendorData.appendingPathComponent("com.example.app"))
        let app = InstalledAppItem(name: "Example", bundleID: "com.example.app", appURL: bundle,
                                   appSizeBytes: SystemCleanerManager.calculateSize(at: bundle, logical: true))
        let scanned = try #require(SystemCleanerManager.addingAppLeftovers(to: [app], in: library).first)
        #expect(scanned.appSizeBytes == 12_100)
        #expect(scanned.totalSizeBytes == 13_400)
        #expect(scanned.leftovers.count == 3)
    }

    @Test func automaticUninstallIncludesOnlyUnambiguousMatches() {
        let app = InstalledAppItem(name: "HyperMac", bundleID: "com.example.hypermac",
                                   appURL: URL(fileURLWithPath: "/Applications/HyperMac.app"), appSizeBytes: 0)
        let copy = InstalledAppItem(name: "HyperMac", bundleID: app.bundleID,
                                    appURL: URL(fileURLWithPath: "/Other/HyperMac.app"), appSizeBytes: 0)
        let sibling = InstalledAppItem(name: "HyperMac Beta", bundleID: "com.example.hypermac.beta",
                                       appURL: URL(fileURLWithPath: "/Applications/HyperMac Beta.app"), appSizeBytes: 0)
        #expect(SystemCleanerManager.relatedFileMatch("com.example.hypermac.plist", app: app, otherApps: [sibling],
                                                      allowsAppName: false) == true)
        #expect(SystemCleanerManager.relatedFileMatch("HyperMac", app: app, otherApps: [sibling],
                                                      allowsAppName: true) == false)
        #expect(SystemCleanerManager.relatedFileMatch("HyperMac", app: app, otherApps: [],
                                                      allowsAppName: false) == nil)
        #expect(SystemCleanerManager.relatedFileMatch("HyperMac.Beta.plist", app: app, otherApps: [],
                                                      allowsAppName: true) == nil)
        #expect(SystemCleanerManager.relatedFileMatch(sibling.bundleID, app: app, otherApps: [sibling],
                                                      allowsAppName: true) == nil)
        #expect(SystemCleanerManager.relatedFileMatch(app.bundleID, app: app, otherApps: [copy],
                                                      allowsAppName: true) == nil)
    }

    @Test func uninstallFindsHelperCookieAndUpdaterFiles() {
        let app = InstalledAppItem(name: "Discord", bundleID: "com.hnc.Discord",
                                   appURL: URL(fileURLWithPath: "/Applications/Discord.app"), appSizeBytes: 0)
        for name in ["com.hnc.Discord.binarycookies", "com.hnc.Discord.helper.Renderer.plist",
                     "com.hnc.Discord.ShipIt", "com.hnc.Discord.1D63C139-CB2C-53FC-9BA4-48B47205F11E.plist"] {
            #expect(SystemCleanerManager.relatedFileMatch(name, app: app, otherApps: [], allowsAppName: false) == true)
        }
        #expect(SystemCleanerManager.relatedFileMatch("com.hnc.DiscordCanary.plist", app: app, otherApps: [],
                                                      allowsAppName: false) == nil)
        let vendor = InstalledAppItem(name: "Vendor", bundleID: "com.hnc",
                                      appURL: URL(fileURLWithPath: "/Applications/Vendor.app"), appSizeBytes: 0)
        #expect(SystemCleanerManager.relatedFileMatch("com.hnc.Other.plist", app: vendor, otherApps: [],
                                                      allowsAppName: false) == nil)
        // The more specific installed app keeps its own files, while the shorter ID does not block a match.
        let canary = InstalledAppItem(name: "Discord Helper", bundleID: "com.hnc.Discord.helper",
                                      appURL: URL(fileURLWithPath: "/Applications/Helper.app"), appSizeBytes: 0)
        #expect(SystemCleanerManager.relatedFileMatch("com.hnc.Discord.helper.Renderer.plist", app: app,
                                                      otherApps: [canary], allowsAppName: false) == nil)
        #expect(SystemCleanerManager.relatedFileMatch("com.hnc.Discord.helper.Renderer.plist", app: canary,
                                                      otherApps: [app], allowsAppName: false) == true)
    }

    @Test func uninstallFindsConfigFolderAndCrashReporterState() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        let library = home.appendingPathComponent("Library")
        let crash = library.appendingPathComponent("Application Support/CrashReporter")
        try fm.createDirectory(at: crash, withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".config/wireshark"), withIntermediateDirectories: true)
        try Data(count: 10).write(to: home.appendingPathComponent(".config/wireshark-notes"))
        for name in ["Wireshark_1D63C139-CB2C-53FC-9BA4-48B47205F11E.plist", "Wireshark_notauuid.plist",
                     "Other_1D63C139-CB2C-53FC-9BA4-48B47205F11E.plist"] {
            try Data(count: 10).write(to: crash.appendingPathComponent(name))
        }
        let app = InstalledAppItem(name: "Wireshark", bundleID: "org.wireshark.Wireshark",
                                   appURL: URL(fileURLWithPath: "/Applications/Wireshark.app"), appSizeBytes: 0)
        let scanned = try #require(SystemCleanerManager.addingAppLeftovers(to: [app], in: library).first)
        #expect(Set(scanned.leftovers.map { $0.url.lastPathComponent })
                == ["wireshark", "Wireshark_1D63C139-CB2C-53FC-9BA4-48B47205F11E.plist"])
        #expect(SystemCleanerManager.crashReporterAppName("Discord_1D63C139-CB2C-53FC-9BA4-48B47205F11E.plist") == "discord")
        #expect(SystemCleanerManager.crashReporterAppName("_1D63C139-CB2C-53FC-9BA4-48B47205F11E.plist") == nil)
    }

    @Test func trashItemsAreDeletedOnlyFromTheTrashFolder() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let trash = root.appendingPathComponent(".Trash")
        try fm.createDirectory(at: trash.appendingPathComponent("Folder"), withIntermediateDirectories: true)
        let inTrash = trash.appendingPathComponent("old.zip"), outside = root.appendingPathComponent("keep.txt")
        try Data(count: 5).write(to: inTrash)
        try Data(count: 5).write(to: outside)
        let folder: Set<String> = [trash.standardizedFileURL.path + "/"]
        #expect(SystemCleanerManager.deleteDirectChild(inTrash, ofAnyOf: folder))
        #expect(!fm.fileExists(atPath: inTrash.path))
        #expect(!SystemCleanerManager.deleteDirectChild(outside, ofAnyOf: folder))
        #expect(!SystemCleanerManager.deleteDirectChild(trash.appendingPathComponent("Folder/../../keep.txt"), ofAnyOf: folder))
        #expect(fm.fileExists(atPath: outside.path))
        #expect(!SystemCleanerManager.deleteDirectChild(trash, ofAnyOf: folder))
        #expect(SystemCleanerManager.deleteDirectChild(trash.appendingPathComponent("Folder"), ofAnyOf: folder))
    }

    @Test func uninstalledAppsLeaveTheDock() {
        let items: [[String: Any]] = [
            ["tile-data": ["bundle-identifier": "com.hnc.Discord"]],
            ["tile-data": ["bundle-identifier": "com.apple.Safari"]],
            ["tile-type": "spacer-tile"],
        ]
        let kept = SystemCleanerManager.dockAppsKeeping(items, removing: ["com.hnc.discord"])
        #expect(kept.count == 2)
        #expect(!kept.contains { ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String == "com.hnc.Discord" })
    }

    @Test func finderTrashSummaryHandlesLargeTotalsAndUnknownSizes() throws {
        let large = try #require(SystemCleanerManager.parseFinderTrashSummary("53\n2,760136769E+9"))
        #expect(large.count == 53)
        #expect(large.bytes == 2_760_136_769)
        let unavailableSize = try #require(SystemCleanerManager.parseFinderTrashSummary("53"))
        #expect(unavailableSize.count == 53)
        #expect(unavailableSize.bytes == nil)
        let empty = try #require(SystemCleanerManager.parseFinderTrashSummary("0\n0.0"))
        #expect(empty.count == 0)
        #expect(empty.bytes == 0)
        #expect(SystemCleanerManager.parseFinderTrashSummary("") == nil)
    }

    @Test func finderTrashCanBeSelectedWithOnlyAnItemCount() throws {
        let url = URL(fileURLWithPath: "/example/.Trash", isDirectory: true)
        let summary = try #require(SystemCleanerManager.parseFinderTrashSummary("86"))
        let trash = SystemCleanerManager.finderTrashCategory(summary, at: url, isSelected: true)
        #expect(trash.trashItemCount == 86)
        #expect(trash.sizeFormatted.isEmpty)
        #expect(trash.selectableCount == 1)
        #expect(trash.selectedCount == 1)
        #expect(trash.children.first?.id == "trash-all")
        #expect(SystemCleanerManager.finderTrashCategory((0, 0, false), at: url, isSelected: true).selectableCount == 0)
        #expect(SystemCleanerManager.finderTrashCategory(nil, at: url, isSelected: true).selectableCount == 0)
    }

    @Test func finderTrashShowsKnownBytesWhenSomeSizesAreMissing() throws {
        let summary = try #require(SystemCleanerManager.parseFinderTrashSummary("86\n5,33976815E+9\n77"))
        let url = URL(fileURLWithPath: "/example/.Trash", isDirectory: true)
        let trash = SystemCleanerManager.finderTrashCategory(summary, at: url, isSelected: false)
        #expect(trash.trashItemCount == 86)
        #expect(trash.sizeBytes == 5_339_768_150)
        #expect(trash.sizeFormatted.hasPrefix("≥ "))
        #expect(trash.selectableCount == 1)
        #expect(SystemCleanerManager.parseFinderTrashSummary("86\n5339768150\n86")?.sizeIsPartial == false)
    }

    @Test @MainActor func cpuDoesNotReplaceTheLastValueWhenTicksHaveNotAdvanced() {
        let initial = [SystemCoreTicks(user: 20, sys: 10, idle: 70, nice: 0)]
        let later = [SystemCoreTicks(user: 25, sys: 15, idle: 80, nice: 0)]
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: initial) == nil)
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: later) == 50)
        #expect(SystemMonitorManager.computeCPUDelta(from: initial, to: []) == nil)
    }
}
