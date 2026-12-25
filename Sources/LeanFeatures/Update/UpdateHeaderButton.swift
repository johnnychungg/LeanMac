// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import LeanDesignSystem
import LeanDomain

/// A small "Update" pill next to the LeanMac name, shown only while a newer version is available or installing.
/// One click installs it (or restarts into an update that is already prepared).
struct UpdateHeaderButton: View {
    @ObservedObject var updates: UpdateManager
    @Environment(\.season) private var season

    var body: some View {
        switch updates.state {
        case .available(let m):
            pill(title: tr("Update"), help: tr("Install version \(m.version)")) {
                if updates.installBlocker == nil { updates.installAvailable() } else { updates.openReleasePage() }
            }
        case .readyToRestart(let m):
            pill(title: tr("Update"), help: tr("Install version \(m.version)")) { updates.restartNow() }
        case .downloading, .installing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(tr("Updating…")).jFont(12, weight: .semibold).lineLimit(1).fixedSize()
            }
            .foregroundStyle(Pal.accent)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(season == .christmas ? Festive.tile : Pal.accentBg))
        default:
            EmptyView()
        }
    }

    private func pill(title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                LeanIcon("arrow.down.circle.fill", size: 13)
                Text(title).jFont(12, weight: .semibold).lineLimit(1).fixedSize()
            }
            .foregroundStyle(Pal.accent)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(season == .christmas ? Festive.tile : Pal.accentBg))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
