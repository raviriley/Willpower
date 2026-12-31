import Foundation
import Testing
@testable import WillpowerKit

struct EditDraftTests {
    private let calendar = TrustedClock.calendar(timeZone: "UTC")
    private let now = Date(timeIntervalSince1970: 1_800_000_000) // Friday, 08:00 UTC

    // MARK: Saving

    @Test func aSaveKeepsWhatAnotherDeviceChangedMeanwhile() {
        let list = BlocklistConfig(name: "List", domains: ["a.com", "b.com"], keywords: ["old"])
        var draft = EditDraft(list)
        #expect(!draft.hasChanges)
        draft.edited.domains = ["b.com", "c.com", "d.com"]
        draft.edited.blocksAdultContent = true
        #expect(draft.hasChanges)

        var current = list
        current.name = "Renamed"
        current.domains = ["a.com", "b.com", "phone.com", "d.com"]
        current.keywords = []
        current.triggers = [.scheduleBased(ScheduleBasedTrigger(windows: []))]

        let saved = draft.applied(to: current)
        #expect(saved.domains == ["b.com", "phone.com", "d.com", "c.com"])
        #expect(saved.name == "Renamed")
        #expect(saved.keywords.isEmpty)
        #expect(saved.triggers == current.triggers)
        #expect(saved.blocksAdultContent)
    }

    @Test func aSaveOverAnUnchangedListGivesTheDraft() {
        let game = BlockedApp(bundleIdentifier: "com.example.game", name: "Game")
        let list = BlocklistConfig(name: "List", domains: ["a.com"], apps: [game], mode: .allow)
        var draft = EditDraft(list)
        draft.edited.name = "New name"
        draft.edited.domains = ["b.com"]
        draft.edited.apps = []
        draft.edited.keywords = ["word"]
        draft.edited.isStrict = true
        #expect(draft.applied(to: list) == draft.edited)
    }

    @Test func aTriggerKeepsWhatAnotherDeviceChangedMeanwhile() {
        let first = URLPattern(pattern: "a.com", associatedDomain: "a.com")
        let second = URLPattern(pattern: "b.com", associatedDomain: "b.com")
        let trigger = IndependentTrigger(name: "Trigger", urlPatterns: [first], maxVisits: 5, blockDurationSeconds: 3_600)
        var draft = EditDraft(trigger)
        draft.edited.urlPatterns = [second]
        draft.edited.maxVisits = 3

        var current = trigger
        current.isEnabled = false
        current.blockDurationSeconds = 7_200
        let saved = draft.applied(to: current)
        #expect(saved.urlPatterns == [second])
        #expect(saved.maxVisits == 3)
        #expect(saved.blockDurationSeconds == 7_200)
        #expect(!saved.isEnabled)
    }

    // MARK: What a save locks

    private func list(_ mode: BlocklistMode = .block, from startHour: Int? = nil, to endHour: Int = 0) -> BlocklistConfig {
        let window = startHour.map {
            ScheduleBasedTrigger.ScheduleWindow(startHour: $0, startMinute: 0, endHour: endHour, endMinute: 0, weekdays: [6])
        }
        return BlocklistConfig(name: "List", domains: ["a.com", "b.com"], mode: mode,
                               triggers: window.map { [.scheduleBased(ScheduleBasedTrigger(windows: [$0]))] } ?? [])
    }

    private func state(running list: BlocklistConfig, endsAfter seconds: TimeInterval = 3_600, isLocked: Bool = true) -> WillpowerState {
        let block = ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now, expiresAt: now + seconds, isLocked: isLocked)
        return WillpowerState(blocklists: [list], activeBlocks: [block])
    }

    @Test func anAdditionToALockedBlockSaysWhenItEnds() {
        var edited = list()
        let state = state(running: edited)
        #expect(state.lockedEdit(saving: edited, now: now, calendar: calendar) == nil)

        edited.domains = ["b.com", "google.com"]
        edited.apps = [BlockedApp(bundleIdentifier: "com.example.game", name: "Game")]
        edited.keywords = ["word"]
        edited.blocksAdultContent = true
        #expect(state.lockedEdit(saving: edited, now: now, calendar: calendar)
                == LockedEdit(items: ["google.com", "Game", "word", "adult websites"], end: now + 3_600))
    }

    @Test func onlyALockIsWorthAWarning() {
        var edited = list()
        edited.domains.append("google.com")
        #expect(state(running: list(), isLocked: false).lockedEdit(saving: edited, now: now, calendar: calendar) == nil)
        #expect(WillpowerState(blocklists: [list()]).lockedEdit(saving: edited, now: now, calendar: calendar) == nil)
        #expect(state(running: list(), endsAfter: -1).lockedEdit(saving: edited, now: now, calendar: calendar) == nil)
    }

    @Test func aScheduleThatIsOnMakesTheLockLonger() {
        let scheduled = list(from: 7, to: 11)
        var edited = scheduled
        edited.domains.append("google.com")
        let end = now + 3 * 3_600
        for isLocked in [true, false] {
            let state = state(running: scheduled, isLocked: isLocked)
            #expect(state.lockedEdit(saving: edited, now: now, calendar: calendar)?.end == end)
        }
    }

    @Test func aStrictAllowlistKeepsARemovedWebsiteClosed() {
        var edited = list(.allow)
        let state = state(running: edited)
        edited.domains = ["a.com"]
        #expect(state.lockedEdit(saving: edited, now: now, calendar: calendar) == nil)

        edited.isStrict = true
        #expect(state.lockedEdit(saving: edited, now: now, calendar: calendar) == LockedEdit(items: ["b.com"], end: now + 3_600))
        edited.domains.append("b.com")
        #expect(state.lockedEdit(saving: edited, now: now, calendar: calendar) == nil)
    }

    @Test(arguments: [0, 86_400]) func aTriggerWarnsWhenTheDaemonWouldStartItsBlock(commitmentDelay: Int) {
        let patterns = ["a.com", "b.com"].map { URLPattern(pattern: $0, associatedDomain: $0) }
        let saved = IndependentTrigger(name: "Trigger", urlPatterns: patterns, maxVisits: 9, blockDurationSeconds: 3_600)
        let records = patterns.map { VisitRecord(patternId: $0.id, pattern: $0.pattern, visitCount: 3, lastDailyResetDate: now) }
        let state = WillpowerState(blocklists: [], independentTriggers: [saved], visitRecords: records, commitmentDelay: commitmentDelay)

        // Each case removes a pattern or not, and sets a new limit.
        for (count, maxVisits) in [(2, 9), (2, 6), (1, 6), (1, 3), (1, 4), (2, 20)] {
            var edited = saved
            edited.urlPatterns = Array(patterns.prefix(count))
            edited.maxVisits = maxVisits
            var after = state
            _ = DaemonCore.apply(.updateIndependentTriggers([edited]), to: &after, now: now)
            DaemonCore.tick(&after, now: now, calendar: calendar)
            #expect((state.visitsStartingBlock(saving: edited) != nil) == !after.activeBlocks.isEmpty, "\(count) patterns, limit \(maxVisits)")
        }
    }

    /// Runs the case from the report: a website added by mistake while a schedule runs.
    @Test func theDaemonHoldsTheAdditionUntilTheTimeTheEditorSaid() throws {
        let scheduled = list(from: 7, to: 11)
        var state = WillpowerState(blocklists: [scheduled])
        DaemonCore.tick(&state, now: now, calendar: calendar)
        var draft = EditDraft(scheduled)
        draft.edited.domains.append("google.com")
        let promised = try #require(state.lockedEdit(saving: draft.edited, now: now, calendar: calendar))

        _ = DaemonCore.apply(.updateBlocklists([draft.applied(to: scheduled)]), to: &state, now: now)
        #expect(DaemonCore.enforcementTargets(for: state, now: promised.end - 1).blockedDomains.contains("google.com"))
        DaemonCore.tick(&state, now: promised.end, calendar: calendar)
        #expect(state.activeBlocks.isEmpty)
    }
}
