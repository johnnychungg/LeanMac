// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import LeanDomain
import IOKit
import SystemConfiguration

/// Reads the facts a report carries (versions, model, architecture, locale) and the names to redact.
public enum SystemReportEnvironment {
    public static func make(bundle: Bundle = .main, logPath: String = FileLogSink.defaultPath) -> ReportEnvironment {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        let build = Int(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
        let os = ProcessInfo.processInfo.operatingSystemVersion
        // SystemConfiguration reads the names locally; Host/ProcessInfo.hostName can block on DNS for seconds.
        var identifiers = [NSUserName(), NSFullUserName()]
        if let computer = SCDynamicStoreCopyComputerName(nil, nil) as String? { identifiers.append(computer) }
        if let local = SCDynamicStoreCopyLocalHostName(nil) as String? {
            identifiers.append(local)
            identifiers.append(local + ".local")
        }
        identifiers.append(contentsOf: NSFullUserName().split(separator: " ").map(String.init))
        identifiers.append(contentsOf: ioPlatformSerial().map { [$0] } ?? [])
        return ReportEnvironment(
            appVersion: version, appBuild: build,
            osVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            model: sysctlString("hw.model") ?? "unknown",
            arch: machineArch(),
            locale: Locale.current.identifier,
            redactor: LogRedactor(homeDirectory: NSHomeDirectory(), identifiers: identifiers),
            logFiles: [URL(fileURLWithPath: logPath + ".1"), URL(fileURLWithPath: logPath)])
    }

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    static func machineArch() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) { String(cString: $0) }
        }
    }

    /// The Mac's serial number, so it can be removed from logs if any line ever contains it.
    static func ioPlatformSerial() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "IOPlatformSerialNumber" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
    }
}
