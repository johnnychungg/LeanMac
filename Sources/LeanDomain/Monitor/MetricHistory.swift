// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The most recent values of one reading, oldest first, for the small charts. Kept in memory only.
public struct MetricHistory: Equatable, Sendable {
    /// About two minutes at the 2.5 s sampling interval.
    public static let capacity = 48
    /// Most readings are taken only while the popover is open. A short pause keeps the earlier values, so the charts are
    /// filled when it opens again; after a longer one they are too old to show.
    public static let maximumGap: TimeInterval = 600
    /// Samples closer together than this replace the last one (an extra sample is taken when a screen opens).
    public static let minimumInterval: TimeInterval = 1

    public private(set) var values: [Double] = []
    private var lastDate: Date?

    public init() {}

    public mutating func record(_ value: Double, at date: Date = Date()) {
        guard value.isFinite else { return }
        if let lastDate {
            let elapsed = date.timeIntervalSince(lastDate)
            if elapsed < 0 || elapsed > Self.maximumGap {
                values.removeAll()
            } else if elapsed < Self.minimumInterval, !values.isEmpty {
                values[values.count - 1] = value
                return
            }
        }
        values.append(value)
        if values.count > Self.capacity { values.removeFirst(values.count - Self.capacity) }
        lastDate = date
    }

    /// Average of the last `count` values: a short spike does not count as a lasting state.
    public func recentAverage(_ count: Int = 4) -> Double? {
        let recent = values.suffix(max(count, 1))
        return recent.isEmpty ? nil : recent.reduce(0, +) / Double(recent.count)
    }
}
