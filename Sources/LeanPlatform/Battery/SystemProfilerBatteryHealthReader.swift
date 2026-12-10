// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import LeanDomain

/// Reads macOS's "Maximum Capacity" from `system_profiler SPPowerDataType -json` (about 0.2 s).
public struct SystemProfilerBatteryHealthReader: BatteryHealthReading {
    private let shell: ShellRunning

    public init(shell: ShellRunning) { self.shell = shell }

    public func maximumCapacityPercent() -> Int? {
        let result = shell.execute("/usr/sbin/system_profiler", arguments: ["SPPowerDataType", "-json"], timeout: 15)
        guard result.exitCode == 0 else {
            appLog("Battery health: system_profiler exited with \(result.exitCode)")
            return nil
        }
        return BatteryCapacity.maximumCapacity(fromSystemProfilerJSON: Data(result.output.utf8))
    }
}
