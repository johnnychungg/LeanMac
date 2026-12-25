// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A look the popover wears for a few days a year. The colors of readings and warnings stay the same.
public enum SeasonalTheme: Sendable {
    case christmas

    /// The theme for `date` in local time, or nil for the default look. Christmas runs from 20 December to 6 January
    /// (Epiphany, the traditional end of the season), inclusive.
    public static func active(on date: Date = Date(), timeZone: TimeZone = .current) -> SeasonalTheme? {
        // Always Gregorian: the user's own calendar may number months and days differently.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.dateComponents([.month, .day], from: date)
        switch (day.month, day.day) {
        case (12, let number?) where number >= 20: return .christmas
        case (1, let number?) where number <= 6: return .christmas
        default: return nil
        }
    }
}
