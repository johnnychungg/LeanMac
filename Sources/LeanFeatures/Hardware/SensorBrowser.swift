// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import LeanDesignSystem
import LeanDomain

struct SensorValueRow: View {
    let reading: SensorReading

    var body: some View {
        HStack {
            Text(reading.displayName)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                let level = MonLevel.temp(reading.temp)
                Text(String(format: "%.1f °C", reading.temp)).monospacedDigit()
                Text(level.temperatureLabel).font(.caption2)
            }.foregroundStyle(MonLevel.temp(reading.temp).color)
        }.font(.callout)
    }
}

struct SensorBrowser: View {
    let readings: [SensorReading]
    let back: () -> Void
    @State private var query = ""
    @State private var page = 0
    private let pageSize = 6

    var body: some View {
        let matches = readings
            .filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) || $0.category.localizedCaseInsensitiveContains(query) }
            .sorted { ($0.category, $0.displayName, $0.id) < ($1.category, $1.displayName, $1.id) }
        let lastPage = max(0, (matches.count - 1) / pageSize)
        let currentPage = min(page, lastPage)
        let start = currentPage * pageSize
        VStack(alignment: .leading, spacing: 10) {
            Button(action: back) { Label(tr("Monitor"), systemImage: "chevron.left") }.buttonStyle(.link)
            Text(tr("Temperature sensors")).font(.headline)
            TextField(tr("Find a sensor"), text: $query)
                .onChange(of: query) { _, _ in page = 0 }
            if matches.isEmpty {
                Text(tr("No matching sensors")).foregroundStyle(Pal.ink2)
            } else {
                let current = Array(matches.dropFirst(start).prefix(pageSize))
                ForEach(Array(current.enumerated()), id: \.element.id) { index, reading in
                    if index == 0 || current[index - 1].category != reading.category {
                        Text(reading.category).font(.caption.weight(.semibold)).foregroundStyle(Pal.ink2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    JDivider()
                    SensorValueRow(reading: reading)
                }
                HStack {
                    Text("\(start + 1)–\(min(start + pageSize, matches.count)) / \(matches.count)").monospacedDigit()
                    Spacer()
                    Button(tr("Previous page")) { page = currentPage - 1 }.disabled(currentPage == 0)
                    Button(tr("Next page")) { page = currentPage + 1 }.disabled(currentPage == lastPage)
                }.controlSize(.small)
            }
        }.jCard()
    }
}
