// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import LeanDomain
import LeanDesignSystem

@MainActor
final class MemoryReclaimManager: ObservableObject {
    static let shared = MemoryReclaimManager()

    enum State { case idle, running, completed, failed }
    @Published private(set) var state: State = .idle
    private let helper: HelperGateway

    init(helper: HelperGateway = BatteryServices.current.helper) {
        self.helper = helper
    }

    func reclaim() async {
        guard state != .running else { return }
        state = .running
        let result = await Task.detached(priority: .userInitiated) { [helper] in
            helper.run(.purgeMemoryCache)
        }.value
        state = result.exitCode == 0 ? .completed : .failed
    }
}

struct OptimizeMacCard: View {
    @ObservedObject var battery: BatteryManager
    @Binding var isExpanded: Bool
    let scanStorage: () -> Void
    let reviewStartup: () -> Void
    @ObservedObject private var memory = MemoryReclaimManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    JIcon(name: "gauge.with.dots.needle.67percent")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Optimize Mac")).font(.headline).foregroundStyle(Pal.ink)
                        Text(tr("Memory, storage and startup")).font(.caption).foregroundStyle(Pal.ink2)
                    }
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold)).foregroundStyle(Pal.ink3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                JDivider()
                memoryRow
                JDivider()
                Button(action: scanStorage) {
                    actionLabel(tr("Scan storage"), icon: "internaldrive")
                }.buttonStyle(.plain)
                JDivider()
                Button(action: reviewStartup) {
                    actionLabel(tr("Review startup items"), icon: "power")
                }.buttonStyle(.plain)
            }
        }
        .controlSize(.small)
        .jCard()
    }

    private var memoryRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Label("RAM", systemImage: "memorychip")
                JInfoButton(text: tr("Clears the file cache in RAM while keeping your apps open."))
                Spacer()
                if memory.state == .running || battery.isInstallingHelper { ProgressView().controlSize(.small) }
                if battery.isHelperInstalled {
                    Button(tr("Free up RAM")) { Task { await memory.reclaim() } }
                        .disabled(memory.state == .running || battery.isRemovingHelper || battery.isInstallingHelper)
                } else {
                    Button(tr("Set up RAM cleanup")) { battery.installHelper(enableChargeProtection: false) }
                        .disabled(battery.isInstallingHelper || battery.isRemovingHelper)
                }
            }
            if !battery.isHelperInstalled {
                Text(tr("One-time administrator approval for RAM cleanup."))
                    .font(.caption).foregroundStyle(Pal.ink2)
            } else if memory.state == .completed {
                Text(tr("Memory file cache cleared")).font(.caption).foregroundStyle(Pal.ink2)
            } else if memory.state == .failed {
                Text(tr("Could not clear the memory file cache")).font(.caption).foregroundStyle(Pal.warn)
            }
        }
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Pal.ink3)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}
