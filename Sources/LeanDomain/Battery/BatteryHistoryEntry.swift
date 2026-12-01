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
        return Array(entries.lazy.filter { $0.date >= cutoff }.suffix(120))
    }
}
