// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A look the popover wears for a few days a year. The colors of readings and warnings stay the same.
public enum SeasonalTheme: Sendable {
    case christmas

    /// The theme for `date` in local time, or nil for the default look. Christmas runs from 20 to 26 December, inclusive.
    public static func active(on date: Date = Date(), timeZone: TimeZone = .current) -> SeasonalTheme? {
        // Always Gregorian: the user's own calendar may number months and days differently.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.dateComponents([.month, .day], from: date)
        guard day.month == 12, let number = day.day, (20...26).contains(number) else { return nil }
        return .christmas
    }
}
