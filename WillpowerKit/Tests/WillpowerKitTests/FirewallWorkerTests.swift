import Foundation
import os
import Testing
@testable import WillpowerKit

struct FirewallWorkerTests {
    private func targets(_ domain: String) -> EnforcementTargets {
        EnforcementTargets(blockedDomains: [domain], allowedDomains: [], isAllowListActive: false)
    }

    @Test func submissionsDuringApplyCoalesceToNewestTargets() throws {
        let a = targets("a.example")
        let b = targets("b.example")
        let c = targets("c.example")
        let received = OSAllocatedUnfairLock(initialState: [EnforcementTargets]())
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let worker = FirewallWorker(apply: { targets in
            received.withLock { $0.append(targets) }
            if targets == a {
                started.signal()
                #expect(release.wait(timeout: .now() + 5) == .success)
            } else {
                finished.signal()
            }
        }, onError: { _ in Issue.record("Unexpected apply failure") })

        defer { release.signal() }
        worker.submit(a)
        try #require(started.wait(timeout: .now() + 5) == .success)
        worker.submit(b)
        worker.submit(c)
        release.signal()
        try #require(finished.wait(timeout: .now() + 5) == .success)
        #expect(received.withLock { $0 } == [a, c])
    }

    @Test func successfullyAppliedTargetsAreSkipped() throws {
        let a = targets("a.example")
        let b = targets("b.example")
        let received = OSAllocatedUnfairLock(initialState: [EnforcementTargets]())
        let applied = DispatchSemaphore(value: 0)
        let worker = FirewallWorker(apply: { targets in
            received.withLock { $0.append(targets) }
            applied.signal()
        }, onError: { _ in Issue.record("Unexpected apply failure") })

        worker.submit(a)
        try #require(applied.wait(timeout: .now() + 5) == .success)
        worker.submit(a)
        #expect(applied.wait(timeout: .now() + 0.2) == .timedOut)
        worker.submit(b)
        try #require(applied.wait(timeout: .now() + 5) == .success)
        #expect(received.withLock { $0 } == [a, b])
    }

    @Test func failedTargetsAreRetriedAfterTheRetryInterval() throws {
        enum ApplyError: Error { case failed }
        let a = targets("a.example")
        let b = targets("b.example")
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_000))
        let received = OSAllocatedUnfairLock(initialState: [EnforcementTargets]())
        let failed = DispatchSemaphore(value: 0)
        let succeeded = DispatchSemaphore(value: 0)
        let worker = FirewallWorker(retryInterval: 60, now: { clock.withLock { $0 } }, apply: { targets in
            let attempt = received.withLock {
                $0.append(targets)
                return $0.count
            }
            if attempt == 1 { throw ApplyError.failed }
            succeeded.signal()
        }, onError: { error in
            #expect(error is ApplyError)
            failed.signal()
        })

        worker.submit(a)
        try #require(failed.wait(timeout: .now() + 5) == .success)

        clock.withLock { $0 = $0.addingTimeInterval(5) }
        worker.submit(a)
        #expect(succeeded.wait(timeout: .now() + 0.3) == .timedOut)

        clock.withLock { $0 = $0.addingTimeInterval(60) }
        worker.submit(a)
        try #require(succeeded.wait(timeout: .now() + 5) == .success)
        #expect(received.withLock { $0 } == [a, a])

        worker.submit(b)
        try #require(succeeded.wait(timeout: .now() + 5) == .success)
        #expect(received.withLock { $0 } == [a, a, b])
    }

    @Test func differentTargetsApplyRightAfterAFailure() throws {
        enum ApplyError: Error { case failed }
        let a = targets("a.example")
        let b = targets("b.example")
        let received = OSAllocatedUnfairLock(initialState: [EnforcementTargets]())
        let failed = DispatchSemaphore(value: 0)
        let succeeded = DispatchSemaphore(value: 0)
        let worker = FirewallWorker(retryInterval: 3_600, apply: { targets in
            received.withLock { $0.append(targets) }
            if targets == a { throw ApplyError.failed }
            succeeded.signal()
        }, onError: { _ in failed.signal() })

        worker.submit(a)
        try #require(failed.wait(timeout: .now() + 5) == .success)
        worker.submit(b)
        try #require(succeeded.wait(timeout: .now() + 5) == .success)
        #expect(received.withLock { $0 } == [a, b])
    }

    @Test func previouslyAppliedTargetsApplyAgainAfterAFailure() throws {
        enum ApplyError: Error { case failed }
        let a = targets("a.example")
        let b = targets("b.example")
        let received = OSAllocatedUnfairLock(initialState: [EnforcementTargets]())
        let done = DispatchSemaphore(value: 0)
        let worker = FirewallWorker(retryInterval: 3_600, apply: { targets in
            received.withLock { $0.append(targets) }
            if targets == b { throw ApplyError.failed }
            done.signal()
        }, onError: { _ in done.signal() })

        worker.submit(a)
        try #require(done.wait(timeout: .now() + 5) == .success)
        worker.submit(b)
        try #require(done.wait(timeout: .now() + 5) == .success)
        worker.submit(a)
        _ = done.wait(timeout: .now() + 1)
        #expect(received.withLock { $0 } == [a, b, a])
    }

    @Test func rulesThatDisappearAreAppliedAgain() throws {
        let a = targets("a.example")
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_000))
        let isIntact = OSAllocatedUnfairLock(initialState: true)
        let applied = DispatchSemaphore(value: 0)
        let worker = FirewallWorker(checkInterval: 15, now: { clock.withLock { $0 } }, apply: { _ in applied.signal() },
                                    isIntact: { isIntact.withLock { $0 } }, onError: { _ in Issue.record("Unexpected apply failure") })
        worker.submit(a)
        try #require(applied.wait(timeout: .now() + 5) == .success)

        isIntact.withLock { $0 = false }
        worker.submit(a)
        #expect(applied.wait(timeout: .now() + 0.2) == .timedOut)
        clock.withLock { $0 = $0.addingTimeInterval(15) }
        worker.submit(a)
        try #require(applied.wait(timeout: .now() + 5) == .success)
    }

    @Test func aReloadAppliesTheSameTargetsAgainRightAway() throws {
        enum ApplyError: Error { case failed }
        let a = targets("a.example")
        let steps = OSAllocatedUnfairLock(initialState: [String]())
        let applied = DispatchSemaphore(value: 0)
        let failed = DispatchSemaphore(value: 0)
        let worker = FirewallWorker(retryInterval: 3_600, apply: { _ in
            let isThird = steps.withLock { $0.append("apply"); return $0.count == 3 }
            if isThird { throw ApplyError.failed }
            applied.signal()
        }, forget: { steps.withLock { $0.append("forget") } }, onError: { _ in failed.signal() })

        worker.submit(a)
        try #require(applied.wait(timeout: .now() + 5) == .success)
        worker.submit(a, reload: true)
        try #require(failed.wait(timeout: .now() + 5) == .success)
        worker.submit(a, reload: true)
        try #require(applied.wait(timeout: .now() + 5) == .success)
        worker.submit(a)
        #expect(applied.wait(timeout: .now() + 0.2) == .timedOut)
        #expect(steps.withLock { $0 } == ["apply", "forget", "apply", "forget", "apply"])
    }
}
