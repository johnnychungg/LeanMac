// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Reads what macOS records about the battery's health beyond the live registry values.
public protocol BatteryHealthReading: Sendable {
    /// macOS's "Maximum Capacity" in percent (System Settings → Battery → Battery Health), or nil when it is not
    /// reported. Slow: never call on the main thread.
    func maximumCapacityPercent() -> Int?
    /// Full-charge capacity in mAh from macOS's daily battery log, or nil when there is no recent entry.
    /// Reads files: never call on the main thread.
    func dailyAverageCapacity() -> Int?
}

/// Battery capacity in mAh and the health derived from it.
///
/// Health is the capacity now relative to the design capacity, the battery's capacity when new.
/// The capacity now is the daily figure macOS logs: the live registry values move by several percent within a day,
/// while the daily figure is steady and agrees with counting the charge that goes in during long charges.
/// macOS's own percentage is kept for reference only. How it is calculated is not documented, and it can stay several
/// percent above what the battery holds.
public struct BatteryCapacity: Equatable, Sendable {
    /// Capacity when new, in mAh.
    public var design: Int?
    /// Charge the battery holds when full at the moment, in mAh. Moves with temperature and charge level.
    public var fullCharge: Int?
    /// The live `NominalChargeCapacity`, in mAh.
    public var nominal: Int?
    /// Full-charge capacity from macOS's daily battery log, in mAh.
    public var dailyAverage: Int?
    /// macOS's "Maximum Capacity", in percent.
    public var systemPercent: Int?

    public init(design: Int? = nil, fullCharge: Int? = nil, nominal: Int? = nil, dailyAverage: Int? = nil, systemPercent: Int? = nil) {
        self.design = design
        self.fullCharge = fullCharge
        self.nominal = nominal
        self.dailyAverage = dailyAverage
        self.systemPercent = systemPercent
    }

    /// The daily figure, unless it cannot belong to this battery.
    private var plausibleDailyAverage: Int? {
        guard let design, design > 0, let dailyAverage,
              (0.2...1.3).contains(Double(dailyAverage) / Double(design)) else { return nil }
        return dailyAverage
    }

    /// Best figure for what the battery holds when full, in mAh: the daily log, else a live reading.
    public var current: Int? { plausibleDailyAverage ?? fullCharge ?? nominal }

    /// Current over design capacity; macOS's percentage only when the mAh values are missing. May exceed 100 on a new battery.
    public var healthPercent: Int? {
        guard let design, design > 0, let current, current > 0 else { return systemPercent }
        return Int((Double(current) / Double(design) * 100).rounded())
    }

    /// True while the figures rest on a live reading instead of the daily log.
    public var isEstimate: Bool { plausibleDailyAverage == nil && healthPercent != nil }

    /// How much capacity has been lost, in percent of the design capacity.
    public var wearPercent: Int? { healthPercent.map { max(0, 100 - $0) } }

    /// The newest `NominalChargeCapacity` in macOS's daily battery logs (CSV, UTC timestamps), ignoring entries older
    /// than `maxAge`. Columns are found by name because their set differs between macOS versions.
    public static func dailyAverage(fromLogs logs: [String], now: Date, maxAge: TimeInterval = 30 * 86400) -> Int? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var newest: (date: Date, capacity: Int)?
        for log in logs {
            let lines = log.split(whereSeparator: \.isNewline).map { $0.split(separator: ",", omittingEmptySubsequences: false) }
            guard let header = lines.first, let time = header.firstIndex(of: "TimeStamp"),
                  let value = header.firstIndex(of: "NominalChargeCapacity") else { continue }
            for row in lines.dropFirst() where row.count > max(time, value) {
                guard let capacity = Int(row[value]), capacity > 0, let date = formatter.date(from: String(row[time])),
                      now.timeIntervalSince(date) <= maxAge, date > newest?.date ?? .distantPast else { continue }
                newest = (date, capacity)
            }
        }
        return newest?.capacity
    }

    /// Parses `system_profiler SPPowerDataType -json` and returns the "Maximum Capacity" percent.
    public static func maximumCapacity(fromSystemProfilerJSON data: Data) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPPowerDataType"] as? [[String: Any]] else { return nil }
        for item in items {
            guard let info = item["sppower_battery_health_info"] as? [String: Any] else { continue }
            if let number = info["sppower_battery_health_maximum_capacity"] as? Int { return valid(number) }
            if let text = info["sppower_battery_health_maximum_capacity"] as? String {
                let digits = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
                return Int(digits).flatMap(valid)
            }
        }
        return nil
    }

    private static func valid(_ percent: Int) -> Int? { (1...150).contains(percent) ? percent : nil }
}
