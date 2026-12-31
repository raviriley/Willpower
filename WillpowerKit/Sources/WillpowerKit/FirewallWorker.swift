#if os(macOS)
import Foundation
import os

public final class FirewallWorker: Sendable {
    private struct State {
        var pending: EnforcementTargets?
        var running = false
        var mustReload = false
        var applied: EnforcementTargets?
        var lastFailure: (targets: EnforcementTargets, at: Date)?
        var lastCheck = Date.distantPast
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "Willpower.firewall", qos: .utility)
    private let apply: @Sendable (EnforcementTargets) throws -> Void
    private let isIntact: @Sendable () -> Bool
    private let forget: @Sendable () -> Void
    private let onError: @Sendable (Error) -> Void
    private let retryInterval: TimeInterval
    private let checkInterval: TimeInterval
    private let now: @Sendable () -> Date

    /// A failed update is retried with the same targets at most once per `retryInterval`,
    /// because each PF update flushes the connection state table. A failed update may have
    /// changed PF, so any other targets, including the last applied ones, apply right away.
    /// `now` counts from the last boot, because the user can move the clock and stop every retry.
    /// Applied targets are checked every `checkInterval` and applied again when `isIntact` says they are gone.
    /// `forget` runs before a reload, so `apply` loads the rules even if they did not change.
    public init(
        retryInterval: TimeInterval = 60,
        checkInterval: TimeInterval = 15,
        now: @escaping @Sendable () -> Date = { Date(timeIntervalSinceReferenceDate: ProcessInfo.processInfo.systemUptime) },
        apply: @escaping @Sendable (EnforcementTargets) throws -> Void,
        isIntact: @escaping @Sendable () -> Bool = { true },
        forget: @escaping @Sendable () -> Void = {},
        onError: @escaping @Sendable (Error) -> Void
    ) {
        self.retryInterval = retryInterval
        self.now = now
        self.checkInterval = checkInterval
        self.apply = apply
        self.isIntact = isIntact
        self.forget = forget
        self.onError = onError
    }

    /// `reload` applies the targets right away even if they are already applied, which cuts open connections again.
    public func submit(_ targets: EnforcementTargets, reload: Bool = false) {
        let shouldStart = state.withLock {
            $0.pending = targets
            if reload { $0.mustReload = true }
            guard !$0.running else { return false }
            $0.running = true
            return true
        }
        if shouldStart {
            queue.async { self.drain() }
        }
    }

    private func drain() {
        while let (targets, reload) = state.withLock({ state -> (EnforcementTargets, Bool)? in
            guard let pending = state.pending else {
                state.running = false
                return nil
            }
            state.pending = nil
            let reload = state.mustReload
            state.mustReload = false
            let retryingTooSoon = state.lastFailure.map {
                $0.targets == pending && now() < $0.at.addingTimeInterval(retryInterval)
            } ?? false
            let isCheckDue = pending == state.applied && now().timeIntervalSince(state.lastCheck) >= checkInterval
            guard reload || ((pending != state.applied || isCheckDue) && !retryingTooSoon) else {
                state.running = false
                return nil
            }
            state.lastCheck = now()
            return (pending, reload)
        }) {
            if reload {
                forget()
            } else if state.withLock({ $0.applied == targets }) && isIntact() {
                continue
            }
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
#endif
