// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import LeanDesignSystem
import LeanDomain

/// Settings → Diagnostics: the automatic report switch and the way into "Report a problem".
struct ReportingSettingsCard: View {
    @ObservedObject var reporter: ErrorReporter
    var openReport: () -> Void = { ReportProblemWindow.shared.show() }

    var body: some View {
        groupCard {
            JToggleRow(icon: "ant", title: tr("Send crash and error reports"),
                       subtitle: tr("Automatic, with personal details removed from the log."),
                       isOn: $reporter.isAutomaticEnabled)
                .padding(.vertical, 8)
            JDivider(inset: 40)
            JNavRow(tr("Report a problem…"), icon: "exclamationmark.bubble", action: openReport)
            if reporter.pendingCount > 0 {
                Text(tr("\(reporter.pendingCount) reports waiting to be sent"))
                    .jFont(11).foregroundStyle(Pal.ink3).padding(.bottom, 8)
            }
        }
    }
}
