// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import IOKit.pwr_mgt
import LeanDomain

/// Reads the power assertions that keep the Mac from idle sleep through `IOPMCopyAssertionsByProcess`
/// (no root needed). `caffeinate -w <pid>` is reported as the app it acts for, so Orca shows up as "Orca".
public struct IOPMSleepBlockerReader: SleepBlockerReading {
    private static let blockingTypes: Set<String> = ["PreventUserIdleSystemSleep", "PreventSystemSleep"]
    /// System processes that hold short or display-bound assertions; they are not "an app keeping the Mac awake".
    private static let ignoredProcesses: Set<String> = ["powerd", "WindowServer", "runningboardd", "apsd", "cloudd",
                                                        "nfcd", "bluetoothd", "sharingd", "useractivityd", "backupd"]

    public init() {}

    public func currentBlockers() -> [SleepBlocker] {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess,
              let byProcess = raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var seen = Set<Int32>()
        var result: [SleepBlocker] = []
        for (pidNumber, assertions) in byProcess {
            for assertion in assertions {
                let type = (assertion["AssertionTrueType"] ?? assertion["AssertType"]) as? String ?? ""
                guard Self.blockingTypes.contains(type) else { continue }
                let processName = assertion["Process Name"] as? String ?? ""
                guard !Self.ignoredProcesses.contains(processName) else { continue }
                let pid = (assertion["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value ?? pidNumber.int32Value
                guard pid != ownPID, seen.insert(pid).inserted else { continue }
                let name = processName == "coreaudiod" ? tr("Audio playback")
                    : NSRunningApplication(processIdentifier: pid)?.localizedName
                    ?? (processName.isEmpty ? "pid \(pid)" : processName)
                result.append(SleepBlocker(appName: name, pid: pid))
            }
        }
        return result.sorted { $0.appName < $1.appName }
    }
}
