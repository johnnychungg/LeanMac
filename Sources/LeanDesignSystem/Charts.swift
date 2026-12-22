// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

// Small charts for tiles. They take the tile's tone, so an abnormal reading colors its chart too.
// The number next to a chart carries the value, so charts are hidden from VoiceOver.

/// A filled line of recent values, oldest first, on a fixed scale from 0 to `maximum`.
/// With a single value it draws a dashed level line until the next sample arrives.
package struct JSparkline: View {
    private let values: [Double]
    private let maximum: Double
    private let height: CGFloat
    @Environment(\.jTone) private var tone

    package init(_ values: [Double], maximum: Double = 100, height: CGFloat = 34) {
        self.values = values
        self.maximum = max(maximum, .leastNonzeroMagnitude)
        self.height = height
    }

    package var body: some View {
        Canvas { context, size in
            let points = Self.points(values, maximum: maximum, size: size)
            guard let first = points.first, let last = points.last else { return }
            var line = Path()
            line.move(to: first)
            points.dropFirst().forEach { line.addLine(to: $0) }
            if points.count == 1 {
                line.addLine(to: CGPoint(x: size.width, y: first.y))
                context.stroke(line, with: .color(tone.graph.opacity(0.5)), style: StrokeStyle(lineWidth: 2, dash: [3, 4]))
                return
            }
            var area = line
            area.addLine(to: CGPoint(x: last.x, y: size.height))
            area.addLine(to: CGPoint(x: first.x, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .color(tone.graph.opacity(0.16)))
            context.stroke(line, with: .color(tone.graph), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .accessibilityHidden(true)
    }

    /// Values spread over the full width; the line stays 2pt away from the top and bottom edges.
    package static func points(_ values: [Double], maximum: Double, size: CGSize) -> [CGPoint] {
        let step = values.count > 1 ? size.width / CGFloat(values.count - 1) : 0
        return values.enumerated().map { index, value in
            let fraction = min(max(value / maximum, 0), 1)
            return CGPoint(x: CGFloat(index) * step, y: size.height - 2 - fraction * (size.height - 4))
        }
    }
}

/// A round gauge with content in the middle.
package struct JRing<Center: View>: View {
    private let fraction: Double
    private let size: CGFloat
    private let center: Center
    @Environment(\.jTone) private var tone

    package init(_ fraction: Double, size: CGFloat = 132, @ViewBuilder center: () -> Center) {
        self.fraction = min(max(fraction, 0), 1)
        self.size = size
        self.center = center()
    }

    package var body: some View {
        let width = size / 12
        ZStack {
            Circle().stroke(tone.graph.opacity(0.18), lineWidth: width)
            Circle().trim(from: 0, to: fraction)
                .stroke(tone.graph, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
            center
        }
        .padding(size / 15)
        .frame(width: size, height: size)
    }
}

/// A row of small bars filled up to `fraction`, for readings on a fixed scale such as a temperature.
package struct JSegments: View {
    private let fraction: Double
    private let count: Int
    private let height: CGFloat
    @Environment(\.jTone) private var tone

    package init(_ fraction: Double, count: Int = 20, height: CGFloat = 16) {
        self.fraction = min(max(fraction, 0), 1)
        self.count = count
        self.height = height
    }

    package var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<count, id: \.self) { index in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Double(index) / Double(count) < fraction ? tone.graph : Pal.ink.opacity(0.14))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
