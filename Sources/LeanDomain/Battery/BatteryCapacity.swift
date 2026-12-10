// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Reads macOS's own "Maximum Capacity" (System Settings → Battery → Battery Health).
/// The value is computed privately by macOS; the battery registry only offers the inputs.
public protocol BatteryHealthReading: Sendable {
    /// Percent of the design capacity, or nil when macOS does not report it. Slow: never call on the main thread.
    func maximumCapacityPercent() -> Int?
}

/// Battery capacity in mAh and the health derived from it.
///
/// Health is the capacity now relative to the design capacity, the battery's capacity when new.
/// macOS's figure is preferred because it is what System Settings shows; it is smoothed and recalibrated by macOS,
/// so it can differ by a few percent from a ratio of the raw registry values. Without it the health is estimated
/// from the nominal charge capacity.
public struct BatteryCapacity: Equatable, Sendable {
    /// Capacity when new, in mAh.
    public var design: Int?
    /// Charge the battery holds when full at the moment, in mAh. Moves with temperature and charge level.
    public var fullCharge: Int?
    /// The gauge's smoothed full-charge capacity, in mAh.
    public var nominal: Int?
    /// macOS's "Maximum Capacity", in percent.
    public var systemPercent: Int?

    public init(design: Int? = nil, fullCharge: Int? = nil, nominal: Int? = nil, systemPercent: Int? = nil) {
        self.design = design
        self.fullCharge = fullCharge
        self.nominal = nominal
        self.systemPercent = systemPercent
    }

    /// Nominal (or, failing that, full-charge) capacity over design capacity. May exceed 100 on a new battery.
    public var estimatedPercent: Int? {
        guard let design, design > 0, let now = nominal ?? fullCharge, now > 0 else { return nil }
        return Int((Double(now) / Double(design) * 100).rounded())
    }

    public var healthPercent: Int? { systemPercent ?? estimatedPercent }
    public var isEstimate: Bool { systemPercent == nil && estimatedPercent != nil }

    /// How much capacity has been lost, in percent of the design capacity.
    public var wearPercent: Int? { healthPercent.map { max(0, 100 - $0) } }

    /// Design capacity minus the capacity macOS's health stands for, in mAh.
    public var lostMilliampHours: Int? {
        guard let design, design > 0, let health = healthPercent else { return nil }
        return max(0, Int((Double(design) * Double(100 - health) / 100).rounded()))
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
