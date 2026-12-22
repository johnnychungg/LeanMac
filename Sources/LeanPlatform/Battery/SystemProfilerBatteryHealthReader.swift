// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import LeanDomain

/// Reads macOS's "Maximum Capacity" from `system_profiler SPPowerDataType -json` (about 0.2 s) and the capacity macOS
/// logs twice a day in `/var/db/Battery/BDC` (world-readable, undocumented: its absence is normal).
public struct SystemProfilerBatteryHealthReader: BatteryHealthReading {
    private let shell: ShellRunning
    private let logDirectory: URL

    public init(shell: ShellRunning, logDirectory: URL = URL(fileURLWithPath: "/var/db/Battery/BDC")) {
        self.shell = shell
        self.logDirectory = logDirectory
    }

    public func dailyAverageCapacity() -> Int? {
        let files = (try? FileManager.default.contentsOfDirectory(at: logDirectory, includingPropertiesForKeys: nil)) ?? []
        // The names end in the date the file was started; an entry of interest is in one of the last few files.
        let recent = files.filter { $0.lastPathComponent.hasPrefix("BDC_Daily_") }
            .sorted { Self.startStamp($0) > Self.startStamp($1) }.prefix(3)
        return BatteryCapacity.dailyAverage(fromLogs: recent.compactMap { try? String(contentsOf: $0, encoding: .utf8) }, now: Date())
    }

    /// `BDC_Daily_version3.3_2026-12-08_02:39:06.csv` → `2026-12-08_02:39:06.csv`, so a version change does not affect the order.
    private static func startStamp(_ file: URL) -> String {
        file.lastPathComponent.split(separator: "_").suffix(2).joined(separator: "_")
    }

    public func maximumCapacityPercent() -> Int? {
        let result = shell.execute("/usr/sbin/system_profiler", arguments: ["SPPowerDataType", "-json"], timeout: 15)
        guard result.exitCode == 0 else {
            appLog("Battery health: system_profiler exited with \(result.exitCode)")
            return nil
        }
        return BatteryCapacity.maximumCapacity(fromSystemProfilerJSON: Data(result.output.utf8))
    }
}
