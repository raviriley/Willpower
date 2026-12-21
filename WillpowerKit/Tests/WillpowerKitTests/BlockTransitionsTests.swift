import Foundation
import Testing
@testable import WillpowerKit

struct BlockTransitionsTests {
    private let now = Date(timeIntervalSince1970: 1_000)

    private func block(reason: ActiveBlock.BlockReason, expiresAt: Date? = nil) -> ActiveBlock {
        ActiveBlock(blocklistId: UUID(), domains: ["example.com"], mode: .block,
                    expiresAt: expiresAt, reason: reason)
    }

    @Test func scheduleStartNotifies() {
        let scheduled = block(reason: .scheduleBasedTrigger, expiresAt: now.addingTimeInterval(60))
        #expect(BlockTransitions.changes(from: [], to: [scheduled], now: now) == [.started(scheduled)])
    }

    @Test func manualStartDoesNotNotify() {
        let manual = block(reason: .timeBasedTrigger, expiresAt: now.addingTimeInterval(60))
        #expect(BlockTransitions.changes(from: [], to: [manual], now: now).isEmpty)
    }

    @Test func extensionDoesNotNotify() {
        let old = block(reason: .scheduleBasedTrigger, expiresAt: now.addingTimeInterval(30))
        var extended = old
        extended.expiresAt = now.addingTimeInterval(90)
        #expect(BlockTransitions.changes(from: [old], to: [extended], now: now).isEmpty)
    }

    @Test func naturalExpiryNotifies() {
        let expired = block(reason: .timeBasedTrigger, expiresAt: now)
        #expect(BlockTransitions.changes(from: [expired], to: [], now: now) == [.ended(expired)])
        #expect(BlockTransitions.changes(from: [expired], to: [expired], now: now) == [.ended(expired)])
    }

    @Test func earlyStopDoesNotNotify() {
        let stopped = block(reason: .timeBasedTrigger, expiresAt: now.addingTimeInterval(60))
        #expect(BlockTransitions.changes(from: [stopped], to: [], now: now).isEmpty)
    }

    @Test func firstSyncSeedsWithoutNotification() {
        let running = block(reason: .scheduleBasedTrigger, expiresAt: now.addingTimeInterval(60))
        #expect(BlockTransitions.changes(from: nil, to: [running], now: now).isEmpty)
    }
}
