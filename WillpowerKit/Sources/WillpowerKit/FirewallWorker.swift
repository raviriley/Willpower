import Foundation
import os

public final class FirewallWorker: Sendable {
    private struct State {
        var pending: EnforcementTargets?
        var running = false
        var applied: EnforcementTargets?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "Willpower.firewall", qos: .utility)
    private let apply: @Sendable (EnforcementTargets) throws -> Void
    private let onError: @Sendable (Error) -> Void

    public init(
        apply: @escaping @Sendable (EnforcementTargets) throws -> Void,
        onError: @escaping @Sendable (Error) -> Void
    ) {
        self.apply = apply
        self.onError = onError
    }

    public func submit(_ targets: EnforcementTargets) {
        let shouldStart = state.withLock {
            $0.pending = targets
            guard !$0.running else { return false }
            $0.running = true
            return true
        }
        if shouldStart {
            queue.async { self.drain() }
        }
    }

    private func drain() {
        while let targets = state.withLock({ state -> EnforcementTargets? in
            guard let pending = state.pending else {
                state.running = false
                return nil
            }
            state.pending = nil
            guard pending != state.applied else {
                state.running = false
                return nil
            }
            return pending
        }) {
            do {
                try apply(targets)
                state.withLock { $0.applied = targets }
            } catch {
                onError(error)
            }
        }
    }
}
