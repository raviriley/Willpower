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

    @Test func failedTargetsAreRetriedOnNextSubmission() throws {
        enum ApplyError: Error { case failed }
        let a = targets("a.example")
        let received = OSAllocatedUnfairLock(initialState: [EnforcementTargets]())
        let failed = DispatchSemaphore(value: 0)
        let succeeded = DispatchSemaphore(value: 0)
        let worker = FirewallWorker(apply: { targets in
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
        worker.submit(a)
        try #require(succeeded.wait(timeout: .now() + 5) == .success)
        #expect(received.withLock { $0 } == [a, a])
    }
}
