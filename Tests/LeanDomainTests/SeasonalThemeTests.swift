// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
import LeanDomain

@Suite("Seasonal theme")
struct SeasonalThemeTests {
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private let hanoi = TimeZone(identifier: "Asia/Ho_Chi_Minh")!

    @Test(arguments: ["2026-12-20T00:00:00+07:00", "2026-12-25T12:00:00+07:00", "2026-12-31T23:59:59+07:00", "2027-01-01T00:00:00+07:00", "2027-01-06T23:59:59+07:00", "2031-12-24T20:00:00+07:00"])
    func christmasDaysAreFestive(day: String) {
        #expect(SeasonalTheme.active(on: date(day), timeZone: hanoi) == .christmas)
    }

    @Test(arguments: ["2026-12-19T23:59:59+07:00", "2027-01-07T00:00:00+07:00", "2026-11-25T12:00:00+07:00", "2027-01-20T12:00:00+07:00", "2027-02-01T00:00:00+07:00"])
    func otherDaysKeepTheDefaultLook(day: String) {
        #expect(SeasonalTheme.active(on: date(day), timeZone: hanoi) == nil)
    }

    @Test func followsLocalTime() {
        let moment = date("2027-01-06T18:00:00Z")   // already the 7th in Hanoi
        #expect(SeasonalTheme.active(on: moment, timeZone: TimeZone(identifier: "UTC")!) == .christmas)
        #expect(SeasonalTheme.active(on: moment, timeZone: hanoi) == nil)
    }
}
