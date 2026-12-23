// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct BatteryHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public struct Status: Codable, Equatable, Sendable {
        public let percent: Int
        public let limit: Int?
        public let pluggedIn: Bool
        public let charging: Bool
        public let adapterWatts: Int
        public let failed: Bool

        public init(percent: Int, limit: Int?, pluggedIn: Bool, charging: Bool, adapterWatts: Int, failed: Bool) {
            self.percent = percent
            self.limit = limit
            self.pluggedIn = pluggedIn
            self.charging = charging
            self.adapterWatts = adapterWatts
            self.failed = failed
        }

        public func hasSameChargeState(as other: Self) -> Bool {
            limit == other.limit && pluggedIn == other.pluggedIn &&
                (pluggedIn && charging) == (other.pluggedIn && other.charging) && failed == other.failed
        }
    }

    public var id: Date { date }
    public let date: Date
    public let status: Status

    public init(date: Date, status: Status) {
        self.date = date
        self.status = status
    }

    public static func retain(_ entries: [Self], now: Date) -> [Self] {
        let cutoff = now.addingTimeInterval(-7 * 24 * 60 * 60)
        var changes: [Self] = []
        for entry in entries where entry.date >= cutoff {
            if changes.last?.status.hasSameChargeState(as: entry.status) != true {
                changes.append(entry)
            }
        }
        return Array(changes.suffix(120))
    }
}

extension BatteryHistoryEntry {
    /// Charge levels at `count` even steps from the first entry to `now`, for a chart. Each entry holds until the next one.
    public static func levels(_ entries: [BatteryHistoryEntry], now: Date, count: Int = 60) -> [Double] {
        guard count > 1, let first = entries.first, now > first.date else { return [] }
        let step = now.timeIntervalSince(first.date) / Double(count - 1)
        var index = 0
        return (0..<count).map { position in
            let date = first.date.addingTimeInterval(Double(position) * step)
            while index + 1 < entries.count, entries[index + 1].date <= date { index += 1 }
            return Double(entries[index].status.percent)
        }
    }
}
