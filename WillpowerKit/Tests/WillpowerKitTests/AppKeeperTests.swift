import Foundation
import Testing
@testable import WillpowerKit

struct AppKeeperTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Which of the checks, five seconds apart, open the app.
    private func opened(_ checks: [(isNeeded: Bool, isRunning: Bool)]) -> [Int] {
        var keeper = AppKeeper()
        return checks.indices.filter {
            keeper.shouldOpen(isNeeded: checks[$0].isNeeded, isRunning: checks[$0].isRunning, uptime: 100 + Double($0) * 5)
        }
    }

    @Test func opensOnlyAfterTheAppStayedAway() {
        // After opening it, the keeper leaves it the same time to start before trying again.
        #expect(opened(Array(repeating: (true, false), count: 8)) == [3, 6])
    }

    @Test func startsOverWhenTheAppComesBackOrIsNotNeeded() {
        #expect(opened([(true, false), (true, false), (true, true), (true, false), (true, false), (true, false)]) == [])
        #expect(opened(Array(repeating: (false, false), count: 8)) == [])
    }

    @Test func onlyTabWatchingNeedsTheApp() {
        func state(keywords: [String], isLocked: Bool) -> WillpowerState {
            let list = BlocklistConfig(name: "List", domains: ["example.com"], keywords: keywords)
            return WillpowerState(blocklists: [list], activeBlocks: [
                ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now, expiresAt: now + 60, isLocked: isLocked)
            ])
        }
        #expect(DaemonCore.needsApp(state(keywords: ["poker"], isLocked: true), now: now))
        #expect(!DaemonCore.needsApp(state(keywords: ["poker"], isLocked: true), now: now + 61))
        #expect(!DaemonCore.needsApp(state(keywords: ["poker"], isLocked: false), now: now))
        #expect(!DaemonCore.needsApp(state(keywords: [], isLocked: true), now: now))

        var limits = WillpowerState(independentTriggers: [IndependentTrigger(name: "Limit", urlPatterns: [], maxVisits: 3, blockDurationSeconds: 60)])
        #expect(!DaemonCore.needsApp(limits, now: now))
        limits.commitmentDelay = 86_400
        #expect(DaemonCore.needsApp(limits, now: now))
    }
}
