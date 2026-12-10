// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
import LeanDomain

@Suite("FanReader")
struct FanReaderTests {
    private struct FakeSMC: SMCReading {
        var keys: [String: [UInt8]]
        func readKeyBytes(_ key: String) -> [UInt8]? { keys[key] }
    }
    private func flt(_ value: Float) -> [UInt8] {
        let bits = value.bitPattern
        return [UInt8(bits & 0xff), UInt8((bits >> 8) & 0xff), UInt8((bits >> 16) & 0xff), UInt8((bits >> 24) & 0xff)]
    }

    @Test func readsTwoFansWithTheirTargets() {
        let smc = FakeSMC(keys: ["FNum": [2], "F0Ac": flt(2325.4), "F0Tg": flt(2317), "F0Mn": flt(1200), "F0Mx": flt(5800),
                                 "F1Ac": flt(2492), "F1Tg": flt(2502), "F1Mn": flt(1200), "F1Mx": flt(5800)])
        #expect(FanReader.read(from: smc) == FanReading(fans: [
            FanInfo(index: 0, rpm: 2325, targetRPM: 2317, minRPM: 1200, maxRPM: 5800),
            FanInfo(index: 1, rpm: 2492, targetRPM: 2502, minRPM: 1200, maxRPM: 5800)], totalCount: 2))
    }

    @Test func distinguishesFanlessMacFromUnavailableSpeeds() {
        #expect(FanReader.read(from: FakeSMC(keys: ["FNum": [0]])) == FanReading(fans: [], totalCount: 0))
        #expect(FanReader.read(from: FakeSMC(keys: [:])) == nil)
        #expect(FanReader.read(from: FakeSMC(keys: ["FNum": [1]])) == nil)
    }

    @Test func keepsTheFansThatCouldBeRead() {
        let reading = FanReader.read(from: FakeSMC(keys: ["FNum": [3], "F0Ac": flt(1800), "F2Ac": flt(1900)]))
        #expect(reading?.fans.map(\.rpm) == [1800, nil, 1900])
        #expect(reading?.totalCount == 3)
    }

    @Test func readsAtMostEightFansAndReportsTheTotal() {
        var keys: [String: [UInt8]] = ["FNum": [10]]
        for i in 0..<10 { keys["F\(i)Ac"] = flt(1000) }
        let reading = FanReader.read(from: FakeSMC(keys: keys))
        #expect(reading?.fans.count == FanReader.maxFans)
        #expect(reading?.totalCount == 10)
    }

    @Test func showsTheTargetInsteadOfTheJitteringSpeed() {
        var history = FanSpeedHistory()
        // Measured on a MacBook Pro: the target held at 2317 while the speed read 2302–2350.
        for rpm in [2325, 2306, 2350, 2302] {
            let fan = FanInfo(index: 0, rpm: rpm, targetRPM: 2317, minRPM: 1200, maxRPM: 5800)
            history.record(FanReading(fans: [fan], totalCount: 1))
            #expect(history.displayRPM(fan) == 2317)
        }
    }

    @Test func averagesAndRoundsWithoutATarget() {
        var history = FanSpeedHistory()
        var shown: Set<Int> = []
        for rpm in [2325, 2306, 2350, 2302, 2335, 2313, 2328] {
            let fan = FanInfo(index: 0, rpm: rpm, minRPM: 0, maxRPM: 0)
            history.record(FanReading(fans: [fan], totalCount: 1))
            shown.insert(history.displayRPM(fan)!)
        }
        #expect(shown.count <= 2)                                   // seven different readings, at most two values shown
        #expect(shown.allSatisfy { $0 % FanSpeedHistory.rounding == 0 })
        #expect(history.displayRPM(FanInfo(index: 1, rpm: nil, minRPM: 0, maxRPM: 0)) == nil)
        #expect(history.displayRPM(FanInfo(index: 1, rpm: 0, minRPM: 0, maxRPM: 0)) == 0)
    }

    @Test func decodesBothSmcFormatsAndRejectsGarbage() {
        #expect(FanReader.decode(flt(0)) == 0)
        #expect(FanReader.decode([0x17, 0x70]) == 1500)                        // fpe2: 0x1770 >> 2
        #expect(FanReader.decode(flt(.nan)) == nil)
        #expect(FanReader.decode(flt(-5)) == nil)
        #expect(FanReader.decode([1, 2, 3]) == nil)
    }
}
