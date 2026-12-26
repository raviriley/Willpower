import Foundation
import Testing
@testable import WillpowerKit

struct WakePlannerTests {
    private let calendar = TrustedClock.calendar(timeZone: "UTC")
    private let now = Date(timeIntervalSince1970: 1_800_000_000) // 08:00 UTC

    private func list(_ windows: [(Int, Int, Int, Int)], domains: [String] = ["example.com"]) -> BlocklistConfig {
        BlocklistConfig(name: "List", domains: domains, triggers: [.scheduleBased(ScheduleBasedTrigger(windows: windows.map {
            .init(startHour: $0.0, startMinute: $0.1, endHour: $0.2, endMinute: $0.3, weekdays: [2])
        }))])
    }

    @Test func schedulesRepeatDailyAndShareEqualTimes() {
        let state = WillpowerState(blocklists: [list([(9, 0, 17, 0)]), list([(9, 0, 17, 0), (22, 30, 6, 0)])])
        let plan = WakePlanner.plan(for: state, now: now, calendar: calendar)
        #expect(plan.wakes == [
            PlannedWake(name: "schedule-540-1020", start: DateComponents(hour: 9, minute: 0), end: DateComponents(hour: 17, minute: 0), repeats: true),
            PlannedWake(name: "schedule-1350-360", start: DateComponents(hour: 22, minute: 30), end: DateComponents(hour: 6, minute: 0), repeats: true)
        ])
        #expect(plan.skippedSchedules == 0)
    }

    @Test func shortWindowsReachTheMinimumLength() {
        let plan = WakePlanner.plan(for: WillpowerState(blocklists: [list([(23, 55, 0, 0)])]), now: now, calendar: calendar)
        #expect(plan.wakes.first?.end == DateComponents(hour: 0, minute: 10))
    }

    @Test func emptyListsAndTriggersNeedNoWake() {
        var disabled = list([(9, 0, 17, 0)])
        disabled.triggers[0].isEnabled = false
        let state = WillpowerState(blocklists: [list([(9, 0, 17, 0)], domains: []), disabled, list([(9, 0, 9, 0)])])
        #expect(WakePlanner.plan(for: state, now: now, calendar: calendar).wakes.isEmpty)
    }

    @Test func blocksWakeThePhoneAtTheMinuteAfterTheyEnd() throws {
        let list = list([])
        var state = WillpowerState(blocklists: [list], activeBlocks: [
            ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now, expiresAt: now + 3_601, isLocked: true),
            ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now, expiresAt: now + 3_650, isLocked: true),
            ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now - 60, expiresAt: now - 1, isLocked: true)
        ])
        let wake = try #require(WakePlanner.plan(for: state, now: now, calendar: calendar).wakes.first)
        let end = try #require(calendar.date(from: wake.end))
        let start = try #require(calendar.date(from: wake.start))
        #expect(end == now + 3_660)
        #expect(end.timeIntervalSince(start) >= 15 * 60)
        #expect(WakePlanner.plan(for: state, now: now, calendar: calendar).wakes.count == 1)

        // The system clock runs an hour behind trusted time, so iOS has to wake an hour earlier by its own clock.
        state.clockOffset = 3_600
        let shifted = try #require(WakePlanner.plan(for: state, now: now, calendar: calendar).wakes.first)
        #expect(calendar.date(from: shifted.end) == now + 60)
    }

    @Test func plansStayInsideTheLimitAndKeepRoomForEnds() {
        let windows = (0..<20).map { ($0, 0, $0, 30) }
        let busy = list(windows)
        var state = WillpowerState(blocklists: [busy])
        state.activeBlocks = (1...10).map {
            ActiveBlock(list: busy, reason: .timeBasedTrigger, startedAt: now, expiresAt: now + Double($0) * 600, isLocked: true)
        }
        let plan = WakePlanner.plan(for: state, now: now, calendar: calendar)
        #expect(plan.wakes.count == WakePlanner.limit)
        #expect(plan.skippedSchedules == 4)
        let ends = plan.wakes.filter { !$0.repeats }.compactMap { calendar.date(from: $0.end) }
        #expect(ends == [now + 600, now + 1_200, now + 1_800, now + 2_400], "the nearest ends win")
    }
}

struct ScreenTimeDomainTests {
    @Test func googleSignInStaysReachable() {
        let result = SiteCatalog.screenTimeDomains(blocking: ["youtube.com", "accounts.youtube.com", "x.com"])
        #expect(result.domains == ["x.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "twitter.com", "youtu.be", "youtube-nocookie.com"])
        #expect(result.skipped == 0)
        #expect(!SiteCatalog.screenTimeDomains(blocking: ["youtu.be"]).domains.contains("youtube.com"))
    }

    @Test func listsStayInsideTheLimit() {
        let result = SiteCatalog.screenTimeDomains(blocking: Set((0..<60).map { "site\($0).com" }))
        #expect(result.domains.count == SiteCatalog.screenTimeLimit)
        #expect(result.skipped == 10)
    }

    @Test func pickedWebsitesComeBeforeSisterSitesAndAfterListedOnes() {
        let listed = Set((0..<46).map { "site\($0).com" }).union(["x.com", "reddit.com"])
        #expect(SiteCatalog.screenTimeDomains(blocking: listed).domains.count == 50)
        let one = SiteCatalog.screenTimeDomains(blocking: listed, leavingRoomFor: 1)
        #expect(one.domains.count == 49)
        #expect(listed.isSubset(of: one.domains))
        let many = SiteCatalog.screenTimeDomains(blocking: listed, leavingRoomFor: 10)
        #expect(Set(many.domains) == listed)
        #expect(many.skipped == 0)
    }
}

struct DeviceAppRulesTests {
    private struct Apps: DeviceAppSelection {
        var names: Set<String> = []
        init() {}
        init(_ names: String...) { self.names = Set(names) }
        var isEmpty: Bool { names.isEmpty }
        func union(_ other: Apps) -> Apps { var copy = self; copy.names.formUnion(other.names); return copy }
        func covers(_ other: Apps) -> Bool { names.isSuperset(of: other.names) }
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let list = BlocklistConfig(name: "Games", domains: [])

    private func state(blockEnds: Date? = nil) -> WillpowerState {
        WillpowerState(blocklists: [list], activeBlocks: blockEnds.map {
            [ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now, expiresAt: $0, isLocked: true)]
        } ?? [])
    }

    @Test func withoutCommitmentTheLastChoiceCounts() {
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("Chess", "Poker"), for: list.id, commitmentDelay: 0, now: now)
        rules.set(Apps("Chess"), for: list.id, commitmentDelay: 0, now: now)
        #expect(rules.lists[list.id] == Apps("Chess"))
        #expect(rules.pending.isEmpty)
    }

    @Test func removalsWaitAndAdditionsDoNot() {
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("Chess", "Poker"), for: list.id, commitmentDelay: 60, now: now)
        rules.set(Apps("Chess", "Snake"), for: list.id, commitmentDelay: 60, now: now)
        #expect(rules.lists[list.id] == Apps("Chess", "Poker", "Snake"))
        #expect(rules.desired(for: list.id) == Apps("Chess", "Snake"))

        rules.set(Apps("Chess", "Snake", "Go"), for: list.id, commitmentDelay: 60, now: now + 30)
        #expect(rules.pending[list.id]?.appliesAt == now + 60, "adding an app keeps the time")
        rules.set(Apps("Chess"), for: list.id, commitmentDelay: 60, now: now + 40)
        #expect(rules.pending[list.id]?.appliesAt == now + 100, "removing another one starts over")

        rules.update(for: state(), now: now + 99)
        #expect(rules.lists[list.id] == Apps("Chess", "Poker", "Snake", "Go"))
        rules.update(for: state(), now: now + 100)
        #expect(rules.lists[list.id] == Apps("Chess"))
        #expect(rules.pending.isEmpty)
    }

    @Test func pickingARemovedAppAgainEndsTheWait() {
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("Chess"), for: list.id, commitmentDelay: 60, now: now)
        rules.set(Apps(), for: list.id, commitmentDelay: 60, now: now)
        rules.set(Apps("Chess"), for: list.id, commitmentDelay: 60, now: now + 1)
        #expect(rules.pending.isEmpty)
    }

    @Test func runningBlocksKeepTheirApps() {
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("Chess"), for: list.id, commitmentDelay: 0, now: now)
        let running = state(blockEnds: now + 100)
        rules.update(for: running, now: now)
        rules.set(Apps("Snake"), for: list.id, commitmentDelay: 0, now: now + 1)
        rules.update(for: running, now: now + 1)
        #expect(rules.enforced == Apps("Chess", "Snake"))
        rules.update(for: running, now: now + 100)
        #expect(rules.enforced.isEmpty)
    }

    @Test func deletedListsTakeTheirAppsAlong() {
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("Chess"), for: list.id, commitmentDelay: 0, now: now)
        rules.update(for: WillpowerState(), now: now)
        #expect(rules.lists.isEmpty)
    }

    @Test func desiredListsShowWaitingChanges() {
        let other = BlocklistConfig(name: "Other", domains: ["a.com", "b.com"])
        var state = WillpowerState(blocklists: [other, list], commitmentDelay: 60)
        var loosened = other
        loosened.domains = ["a.com"]
        _ = DaemonCore.apply(.updateBlocklists([loosened]), to: &state, now: now)
        #expect(DaemonCore.desiredLists(in: state).first?.domains == ["a.com"])
        #expect(state.blocklists.first?.domains.sorted() == ["a.com", "b.com"])

        #expect(Commitment.requestedSettings(in: state).commitmentDelay == 60)
        _ = DaemonCore.apply(.updateCommitmentDelay(seconds: 0), to: &state, now: now)
        #expect(state.commitmentDelay == 60)
        #expect(Commitment.requestedSettings(in: state).commitmentDelay == 0)
    }
}
