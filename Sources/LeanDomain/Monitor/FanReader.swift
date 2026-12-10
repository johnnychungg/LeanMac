// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// One fan as the SMC reports it. LeanMac only reads fans; it never controls them.
public struct FanInfo: Equatable, Sendable {
    public let index: Int
    /// Measured speed. It jitters by tens of rpm around the target; nil when the SMC did not answer.
    public let rpm: Int?
    /// Speed macOS asks the fan to hold (`F*Tg`); nil on Macs that do not report it.
    public let targetRPM: Int?
    public let minRPM: Int
    public let maxRPM: Int

    public init(index: Int, rpm: Int?, targetRPM: Int? = nil, minRPM: Int, maxRPM: Int) {
        self.index = index; self.rpm = rpm; self.targetRPM = targetRPM; self.minRPM = minRPM; self.maxRPM = maxRPM
    }
}

/// The fans LeanMac read, and how many the Mac has.
public struct FanReading: Equatable, Sendable {
    public let fans: [FanInfo]
    /// Fans the SMC reports. Larger than `fans.count` when the Mac has more than `FanReader.maxFans`.
    public let totalCount: Int

    public init(fans: [FanInfo], totalCount: Int) {
        self.fans = fans
        self.totalCount = totalCount
    }
}

public enum FanReader {
    /// Bounds the number of SMC reads. Apple Silicon Macs have at most three fans.
    public static let maxFans = 8

    /// An empty reading on a fanless Mac; nil when the SMC reports no fan count or no fan could be read.
    /// A fan whose speed could not be read is kept with a nil `rpm`, so one bad key does not hide the others.
    public static func read(from smc: SMCReading) -> FanReading? {
        guard let count = smc.readKeyBytes("FNum")?.first else { return nil }
        guard count > 0 else { return FanReading(fans: [], totalCount: 0) }
        let fans = (0..<min(Int(count), maxFans)).map { i in
            FanInfo(index: i,
                    rpm: smc.readKeyBytes("F\(i)Ac").flatMap(decode),
                    targetRPM: smc.readKeyBytes("F\(i)Tg").flatMap(decode),
                    minRPM: smc.readKeyBytes("F\(i)Mn").flatMap(decode) ?? 0,
                    maxRPM: smc.readKeyBytes("F\(i)Mx").flatMap(decode) ?? 0)
        }
        guard fans.contains(where: { $0.rpm != nil }) else { return nil }
        return FanReading(fans: fans, totalCount: Int(count))
    }

    /// Apple Silicon reports a 4-byte little-endian float (`flt `); older Intel Macs a 2-byte fixed point (`fpe2`).
    public static func decode(_ bytes: [UInt8]) -> Int? {
        switch bytes.count {
        case 4:
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            let value = Float(bitPattern: bits)
            guard value.isFinite, value >= 0, value < 100_000 else { return nil }
            return Int(value.rounded())
        case 2:
            return Int((UInt16(bytes[0]) << 8 | UInt16(bytes[1])) >> 2)
        default:
            return nil
        }
    }
}

/// Turns jittery fan readings into a speed worth showing.
///
/// The measured speed wobbles by about ±1% around the target from one reading to the next, so a display of it
/// changes on every refresh while the cooling has not changed. The target only moves when macOS changes the
/// cooling, so it is shown when the Mac reports one; otherwise the average of the last readings, rounded to 50 rpm.
public struct FanSpeedHistory: Equatable, Sendable {
    public static let window = 5
    public static let rounding = 50
    private var samples: [Int: [Int]] = [:]

    public init() {}

    public mutating func record(_ reading: FanReading) {
        for fan in reading.fans {
            guard let rpm = fan.rpm else { continue }
            samples[fan.index, default: []].append(rpm)
            if samples[fan.index]!.count > Self.window { samples[fan.index]!.removeFirst() }
        }
    }

    /// The speed to show for a fan, or nil when it could not be read.
    public func displayRPM(_ fan: FanInfo) -> Int? {
        if let target = fan.targetRPM { return target }
        guard let recent = samples[fan.index], !recent.isEmpty else { return fan.rpm.map(Self.round) }
        return Self.round(recent.reduce(0, +) / recent.count)
    }

    static func round(_ rpm: Int) -> Int { (rpm + rounding / 2) / rounding * rounding }
}
