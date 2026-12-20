import Foundation
import os

public final class FirewallWorker: Sendable {
    private struct State {
        var pending: EnforcementTargets?
        var running = false
        var applied: EnforcementTargets?
        var lastFailure: (targets: EnforcementTargets, at: Date)?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "Willpower.firewall", qos: .utility)
    private let apply: @Sendable (EnforcementTargets) throws -> Void
    private let onError: @Sendable (Error) -> Void
    private let retryInterval: TimeInterval
    private let now: @Sendable () -> Date

    /// A failed update is retried with the same targets at most once per `retryInterval`,
    /// because each PF update flushes the connection state table. A failed update may have
    /// changed PF, so any other targets, including the last applied ones, apply right away.
    public init(
        retryInterval: TimeInterval = 60,
        now: @escaping @Sendable () -> Date = Date.init,
        apply: @escaping @Sendable (EnforcementTargets) throws -> Void,
        onError: @escaping @Sendable (Error) -> Void
    ) {
        self.retryInterval = retryInterval
        self.now = now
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
            let retryingTooSoon = state.lastFailure.map {
                $0.targets == pending && now() < $0.at.addingTimeInterval(retryInterval)
            } ?? false
            guard pending != state.applied, !retryingTooSoon else {
                state.running = false
                return nil
            }
            return pending
        }) {
            do {
                try apply(targets)
                state.withLock {
                    $0.applied = targets
                    $0.lastFailure = nil
                }
            } catch {
                let failedAt = now()
                state.withLock {
                    $0.applied = nil
                    $0.lastFailure = (targets, failedAt)
                }
                onError(error)
            }
        }
    }
}
