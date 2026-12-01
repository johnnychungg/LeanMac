// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import LeanDomain
import LeanDesignSystem

@MainActor
final class MacOptimizationManager: ObservableObject {
    static let shared = MacOptimizationManager()

    struct Result: Equatable {
        let reports: SystemCleanerManager.ReportCleanup?
        let clearedMemoryCache: Bool
    }

    enum State: Equatable {
        case idle, settingUp, cleaningReports, clearingMemory, finished(Result)

        var isRunning: Bool {
            switch self {
            case .settingUp, .cleaningReports, .clearingMemory: return true
            case .idle, .finished: return false
            }
        }
    }

    @Published private(set) var state: State = .idle
    private let helper: HelperGateway

    init(helper: HelperGateway = BatteryServices.current.helper) { self.helper = helper }

    func optimize(battery: BatteryManager, cleaner: SystemCleanerManager) async {
        guard !state.isRunning, !battery.isInstallingHelper, !battery.isRemovingHelper else { return }
        if !battery.isHelperInstalled {
            state = .settingUp
            let ready = await withCheckedContinuation { continuation in
                battery.installHelper(enableChargeProtection: false) {
                    continuation.resume(returning: $0)
                }
            }
            guard ready else {
                state = .idle
                return
            }
        }
        await run { await cleaner.moveOldDiagnosticReportsToTrash() }
    }

    func run(cleanReports: () async -> SystemCleanerManager.ReportCleanup?) async {
        state = .cleaningReports
        let reports = await cleanReports()
        state = .clearingMemory
        let output = await Task.detached(priority: .utility) { [helper] in
            helper.run(.purgeMemoryCache)
        }.value
        state = .finished(Result(reports: reports, clearedMemoryCache: output.exitCode == 0))
    }
}

struct OptimizeMacCard: View {
    @ObservedObject var battery: BatteryManager
    @ObservedObject var cleaner: SystemCleanerManager
    @ObservedObject private var optimization = MacOptimizationManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { await optimization.optimize(battery: battery, cleaner: cleaner) }
            } label: {
                HStack(spacing: 10) {
                    JIcon(name: "gauge.with.dots.needle.67percent")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tr("Optimize Mac")).font(.headline).foregroundStyle(Pal.ink)
                        Text(tr("Clear RAM cache and move old diagnostic reports to Trash."))
                            .font(.caption).foregroundStyle(Pal.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    if optimization.state.isRunning {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.right").font(.caption.weight(.semibold)).foregroundStyle(Pal.accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(optimization.state.isRunning || battery.isInstallingHelper || battery.isRemovingHelper ||
                      cleaner.isScanningJunk || cleaner.isCleaningJunk)

            statusView
        }
        .jCard()
    }

    @ViewBuilder private var statusView: some View {
        switch optimization.state {
        case .idle:
            if !battery.isHelperInstalled {
                status(tr("One-time administrator approval for RAM cleanup."))
            }
        case .settingUp:
            status(tr("Waiting for administrator approval…"))
        case .cleaningReports:
            status(tr("Checking old diagnostic reports…"))
        case .clearingMemory:
            status(tr("Clearing the RAM cache…"))
        case .finished(let result):
            JDivider()
            status(result.clearedMemoryCache ? tr("Memory file cache cleared") : tr("Could not clear the memory file cache"),
                   warning: !result.clearedMemoryCache)
            if let reports = result.reports {
                if reports.moved > 0 { status(tr("Moved \(reports.moved) old report(s) to Trash")) }
                if reports.failed > 0 {
                    status(tr("Could not move \(reports.failed) report(s)"), warning: true)
                } else if reports.moved == 0 {
                    status(tr("No old diagnostic reports to move"))
                }
            } else {
                status(tr("Could not check old diagnostic reports"), warning: true)
            }
        }
    }

    private func status(_ text: String, warning: Bool = false) -> some View {
        Text(text).font(.caption).foregroundStyle(warning ? Pal.warn : Pal.ink2)
    }
}
