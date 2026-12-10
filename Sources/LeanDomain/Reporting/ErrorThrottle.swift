// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Decides whether an automatic error report should be sent, so an error that repeats every few seconds
/// produces one report a day instead of thousands. The state survives restarts.
public struct ErrorThrottle: Codable, Equatable, Sendable {
    public static let perSignatureInterval: TimeInterval = 24 * 3600
    public static let maxPerDay = 20

    private var lastSent: [String: Date] = [:]
    private var day: String = ""
    private var sentToday = 0

    public init() {}

    /// True (and recorded) when a report with this signature may go out now.
    public mutating func allow(_ signature: String, now: Date = Date()) -> Bool {
        let today = Self.dayKey(now)
        if today != day { day = today; sentToday = 0 }
        lastSent = lastSent.filter { now.timeIntervalSince($0.value) < Self.perSignatureInterval }
        guard sentToday < Self.maxPerDay, lastSent[signature] == nil else { return false }
        lastSent[signature] = now
        sentToday += 1
        return true
    }

    private static func dayKey(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}
