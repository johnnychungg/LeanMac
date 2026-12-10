// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import LeanDomain

/// Coordinates adapter writes with the same serial queue as the other battery helper commands.
@MainActor
final class BatteryAdapterController {
    private let helper: HelperGateway
    private let queue: DispatchQueue
    private var generation = 0

    private(set) var isDisconnected = false
    private(set) var isChanging = false

    init(helper: HelperGateway, queue: DispatchQueue) {
        self.helper = helper
        self.queue = queue
    }

    func disconnect(completion: @escaping (Bool) -> Void) {
        guard !isChanging else { return }
        run(.dischargeOn, disconnecting: true, completion: completion)
    }

    func restore(completion: @escaping (Bool) -> Void) {
        guard isDisconnected || isChanging else { completion(true); return }
        run(.dischargeOff, disconnecting: false, completion: completion)
    }

    func restoreBeforeSuspending() {
        guard isDisconnected || isChanging else { return }
        generation += 1
        let helper = self.helper
        let (output, code) = queue.sync { helper.run(.dischargeOff) }
        isChanging = false
        isDisconnected = code != 0
        if code != 0 {
            AppErrors.record("battery.adapter-restore", "Adapter restore failed", message: "(\(code)): \(output.prefix(500))")
        }
    }

    private func run(_ command: HelperCommand, disconnecting: Bool, completion: @escaping (Bool) -> Void) {
        generation += 1
        let request = generation
        isChanging = true
        let helper = self.helper
        queue.async { [weak self] in
            let (output, code) = helper.run(command)
            DispatchQueue.main.async {
                guard let self, self.generation == request else { return }
                let succeeded = code == 0
                self.isChanging = false
                // Keep a failed restore marked disconnected so sleep or quit can retry.
                self.isDisconnected = succeeded == disconnecting
                if !succeeded {
                    AppErrors.record("battery.adapter-command", "Adapter command failed",
                                     message: "\(command) failed (\(code)): \(output.prefix(500))")
                }
                completion(succeeded)
            }
        }
    }
}
