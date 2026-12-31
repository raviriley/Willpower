import Foundation
import Testing
@testable import WillpowerKit

struct CommitmentTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400
    private let calendar = TrustedClock.calendar(timeZone: "America/Los_Angeles")
    private typealias Window = ScheduleBasedTrigger.ScheduleWindow

    private func window(_ start: Int, _ end: Int, _ days: Set<Int> = Window.everyday) -> Window {
        Window(startHour: start, startMinute: 0, endHour: end, endMinute: 0, weekdays: days)
    }

    private func state(_ lists: [BlocklistConfig] = [], triggers: [IndependentTrigger] = []) -> WillpowerState {
        WillpowerState(blocklists: lists, independentTriggers: triggers, commitmentDelay: 86_400)
    }

    private func send(_ command: DaemonCommand, to state: inout WillpowerState, after: TimeInterval = 0) {
        _ = DaemonCore.apply(command, to: &state, now: now.addingTimeInterval(after))
    }

    @Test func withoutCommitmentEverythingAppliesAtOnce() {
        let list = BlocklistConfig(name: "A", domains: ["a.com"])
        var state = WillpowerState(blocklists: [list])
        send(.updateBlocklists([]), to: &state)
        #expect(state.blocklists.isEmpty && state.pendingChanges.isEmpty)
    }

    @Test func tighterChangesApplyAtOnceAndWeakerOnesWait() throws {
        var list = BlocklistConfig(name: "A", domains: ["a.com", "b.com"])
        var state = state([list])
        list.name = "Renamed"
        list.domains = ["b.com", "c.com"]
        send(.updateBlocklists([list]), to: &state)
        #expect(state.blocklists[0].name == "Renamed")
        #expect(Set(state.blocklists[0].domains) == ["a.com", "b.com", "c.com"])
        #expect(try #require(state.pendingChanges.first).appliesAt == now.addingTimeInterval(day))

        DaemonCore.tick(&state, now: now.addingTimeInterval(day - 1), calendar: calendar)
        #expect(state.blocklists[0].domains.contains("a.com"))
        DaemonCore.tick(&state, now: now.addingTimeInterval(day), calendar: calendar)
        #expect(state.blocklists[0].domains == ["b.com", "c.com"])
        #expect(state.pendingChanges.isEmpty)
    }

    @Test func resendingTheSameChangeKeepsItsTime() {
        var list = BlocklistConfig(name: "A", domains: ["a.com", "b.com"])
        var state = state([list])
        list.domains = ["a.com"]
        send(.updateBlocklists([list]), to: &state)
        list.domains = ["a.com", "new.com"]
        list.updatedAt = now.addingTimeInterval(500)
        send(.updateBlocklists([list]), to: &state, after: 500)
        #expect(state.pendingChanges.map(\.appliesAt) == [now.addingTimeInterval(day)])

        list.domains = ["new.com"]
        send(.updateBlocklists([list]), to: &state, after: 1_000)
        #expect(state.pendingChanges.map(\.appliesAt) == [now.addingTimeInterval(day + 1_000)])
    }

    @Test func visitsCountUntilADeletionTakesEffect() {
        func trigger(_ site: String) -> IndependentTrigger {
            IndependentTrigger(name: site, urlPatterns: [URLPattern(pattern: site, associatedDomain: site)], maxVisits: 3, blockDurationSeconds: 60)
        }
        func watched(_ state: WillpowerState, desired: [IndependentTrigger]) -> [String] {
            DaemonCore.patternsToWatch(desired: desired, enforced: state.independentTriggers).map(\.pattern)
        }
        var limit = trigger("a.com")
        var state = state(triggers: [limit])
        send(.deleteIndependentTrigger(triggerId: limit.id), to: &state)
        #expect(watched(state, desired: []) == ["a.com"])
        DaemonCore.tick(&state, now: now.addingTimeInterval(day), calendar: calendar)
        #expect(watched(state, desired: []).isEmpty)

        #expect(watched(state, desired: [limit]) == ["a.com"])
        limit.isEnabled = false
        #expect(watched(state, desired: [limit]).isEmpty)
    }

    @Test func undoingAChangeClearsIt() {
        let list = BlocklistConfig(name: "A", domains: ["a.com"])
        var state = state([list])
        send(.updateBlocklists([]), to: &state)
        #expect(state.blocklists.count == 1 && state.pendingChanges.count == 1)
        send(.updateBlocklists([list]), to: &state, after: 10)
        #expect(state.blocklists.count == 1 && state.pendingChanges.isEmpty)
    }

    @Test func removingAScheduleJustBeforeItStartsDoesNotStopIt() {
        let list = BlocklistConfig(name: "Work", domains: ["a.com"], triggers: [.scheduleBased(ScheduleBasedTrigger(windows: [window(9, 17)]))])
        let morning = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 8, minute: 59))!
        for change in 0..<3 {
            var state = state([list])
            var edited = list
            if change == 0 { edited.triggers = [] }
            if change == 1 { edited.triggers[0].isEnabled = false }
            let desired = change == 2 ? [] : [edited]
            _ = DaemonCore.apply(.updateBlocklists(desired), to: &state, now: morning)
            DaemonCore.tick(&state, now: morning.addingTimeInterval(120), calendar: calendar)
            #expect(state.activeBlocks.count == 1)
        }
    }

    @Test func aScheduleOnlyWaitsWhenItLosesTime() {
        let trigger = TriggerConfig.scheduleBased(ScheduleBasedTrigger(windows: [window(9, 17)]))
        let old = BlocklistConfig(name: "Work", domains: ["a.com"], triggers: [trigger])
        var longer = old
        longer.triggers[0].scheduleBased = ScheduleBasedTrigger(windows: [window(8, 18)])
        #expect(Commitment.tightened(old, longer) == longer)

        var moved = old
        moved.triggers[0].scheduleBased = ScheduleBasedTrigger(windows: [window(10, 18)])
        #expect(Commitment.tightened(old, moved).triggers[0].scheduleBased?.windows.count == 2)

        #expect(Commitment.covers([window(22, 7)], [window(23, 24 % 24)]))
        #expect(!Commitment.covers([window(22, 7, [2])], [window(6, 7, [2])]))
        #expect(Commitment.covers([window(22, 7, [7])], [window(1, 2, [1])]))
    }

    @Test func allowlistAdditionsWaitAndRemovalsApply() {
        var list = BlocklistConfig(name: "Focus", domains: ["docs.com", "mail.com"], mode: .allow)
        var state = state([list])
        list.domains = ["docs.com", "game.com"]
        send(.updateBlocklists([list]), to: &state)
        #expect(state.blocklists[0].domains == ["docs.com"])
        DaemonCore.tick(&state, now: now.addingTimeInterval(day), calendar: calendar)
        #expect(state.blocklists[0].domains == ["docs.com", "game.com"])
    }

    @Test func triggersKeepTheirStricterSettings() {
        let pattern = URLPattern(pattern: "a.com", associatedDomain: "a.com")
        var trigger = IndependentTrigger(name: "T", urlPatterns: [pattern], maxVisits: 3, blockDurationSeconds: 600)
        var state = state(triggers: [trigger])
        trigger.maxVisits = 50
        trigger.blockDurationSeconds = 1_200
        send(.updateIndependentTriggers([trigger]), to: &state)
        #expect(state.independentTriggers[0].maxVisits == 3)
        #expect(state.independentTriggers[0].blockDurationSeconds == 1_200)

        send(.deleteIndependentTrigger(triggerId: trigger.id), to: &state, after: 60)
        #expect(state.independentTriggers.count == 1)
        DaemonCore.tick(&state, now: now.addingTimeInterval(day + 60), calendar: calendar)
        #expect(state.independentTriggers.isEmpty)
    }

    @Test func loweringTheDelayWaitsOutTheOldDelay() {
        var state = state()
        send(.updateCommitmentDelay(seconds: 0), to: &state)
        #expect(state.commitmentDelay == 86_400)
        DaemonCore.tick(&state, now: now.addingTimeInterval(day), calendar: calendar)
        #expect(state.commitmentDelay == 0)
        send(.updateCommitmentDelay(seconds: 3_600), to: &state, after: day)
        #expect(state.commitmentDelay == 3_600)
    }

    @Test func theDelayCanBeAnyNumberOfHoursOrDaysUpToAYear() {
        var state = state()
        for days in [14, 45, 365] {
            send(.updateCommitmentDelay(seconds: days * 86_400), to: &state)
            #expect(state.commitmentDelay == days * 86_400 && state.pendingChanges.isEmpty)
        }
        send(.updateCommitmentDelay(seconds: .max), to: &state)
        #expect(state.commitmentDelay == 365 * 86_400)
        send(.updateCommitmentDelay(seconds: 36 * 3_600), to: &state)
        #expect(state.pendingChanges.map(\.appliesAt) == [now + 365 * day])
    }

    @Test func aShorterEmergencyWaitIsAWeakerSetting() {
        var state = state()
        send(.setEmergencyUnlockWait(seconds: 3_600), to: &state)
        #expect(state.emergencyUnlockWait == 3_600 && state.pendingChanges.isEmpty)
        send(.setEmergencyUnlockWait(seconds: 0), to: &state)
        #expect(state.emergencyUnlockWait == 3_600 && Commitment.requestedSettings(in: state).emergencyUnlockWait == 0)
        // A longer wait than the one asked for keeps its time. A shorter one starts over.
        send(.setEmergencyUnlockWait(seconds: 600), to: &state, after: 60)
        #expect(state.pendingChanges.map(\.appliesAt) == [now + day])
        send(.setEmergencyUnlockWait(seconds: 300), to: &state, after: 120)
        #expect(state.pendingChanges.map(\.appliesAt) == [now + 120 + day])
        DaemonCore.tick(&state, now: now + 120 + day, calendar: calendar)
        #expect(state.emergencyUnlockWait == 300 && state.pendingChanges.isEmpty)
        // Undo sends the wait in force.
        send(.setEmergencyUnlockWait(seconds: 0), to: &state, after: 200_000)
        send(.setEmergencyUnlockWait(seconds: 300), to: &state, after: 200_060)
        #expect(state.emergencyUnlockWait == 300 && state.pendingChanges.isEmpty)
    }

    @Test func aChangeThatFinishesWaitingNeverLoosensALockedBlock() {
        let list = BlocklistConfig(name: "A", domains: ["a.com", "b.com"])
        var state = state([list])
        send(.activateBlocklist(blocklistId: list.id, trigger: .timeBased(TimeBasedTrigger(durationSeconds: 200_000)), isLocked: true), to: &state)
        var edited = list
        edited.domains = ["b.com"]
        send(.updateBlocklists([edited]), to: &state)
        DaemonCore.tick(&state, now: now.addingTimeInterval(day), calendar: calendar)
        #expect(state.blocklists[0].domains == ["b.com"])
        #expect(Set(state.activeBlocks[0].domains) == ["a.com", "b.com"])
    }
}

struct AppDeletionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let calendar = TrustedClock.calendar(timeZone: "UTC")

    @Test func allowingDeletionWaitsLikeAnyOtherLoosening() {
        var state = WillpowerState(commitmentDelay: 86_400)
        #expect(state.mustKeepApps(at: now))
        _ = DaemonCore.apply(.setAppDeletionPrevented(isPrevented: false), to: &state, now: now)
        #expect(state.mustKeepApps(at: now) && !Commitment.requestedAppDeletionPrevention(in: state))
        _ = DaemonCore.apply(.setAppDeletionPrevented(isPrevented: true), to: &state, now: now + 60)
        #expect(state.pendingChanges.isEmpty)
        _ = DaemonCore.apply(.setAppDeletionPrevented(isPrevented: false), to: &state, now: now + 120)
        DaemonCore.tick(&state, now: now + 86_520, calendar: calendar)
        #expect(!state.mustKeepApps(at: now + 86_520))
        #expect(state.mustKeepTimeAutomatic(at: now + 86_520))
    }

    @Test func aLockedBlockAlwaysKeepsTheApps() {
        let list = BlocklistConfig(name: "A", domains: ["a.com"])
        var state = WillpowerState(blocklists: [list])
        _ = DaemonCore.apply(.setAppDeletionPrevented(isPrevented: false), to: &state, now: now)
        #expect(!state.preventsAppDeletion && !state.mustKeepApps(at: now) && !state.mustKeepTimeAutomatic(at: now))
        state.activeBlocks = [ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now, expiresAt: now + 60, isLocked: true)]
        #expect(state.mustKeepApps(at: now) && !state.mustKeepApps(at: now + 60))
    }

    @Test func aScheduleKeepsTheTimeAutomatic() {
        let window = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 17, endMinute: 0, weekdays: [2])
        var list = BlocklistConfig(name: "A", domains: ["a.com"], triggers: [.scheduleBased(ScheduleBasedTrigger(windows: [window]))])
        #expect(WillpowerState(blocklists: [list]).mustKeepTimeAutomatic(at: now))
        list.triggers[0].isEnabled = false
        #expect(!WillpowerState(blocklists: [list]).mustKeepTimeAutomatic(at: now))
    }
}

struct EmergencyUnlockTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let calendar = TrustedClock.calendar(timeZone: "America/Los_Angeles")

    private func blockedState() -> WillpowerState {
        let everyMinute = ScheduleBasedTrigger.ScheduleWindow(startHour: 0, startMinute: 0, endHour: 23, endMinute: 59, weekdays: ScheduleBasedTrigger.ScheduleWindow.everyday)
        let list = BlocklistConfig(name: "A", domains: ["a.com"], triggers: [.scheduleBased(ScheduleBasedTrigger(windows: [everyMinute]))])
        var state = WillpowerState(blocklists: [list])
        state.emergencyUnlockEnabled = true
        DaemonCore.tick(&state, now: now, calendar: calendar)
        return state
    }

    private func send(_ command: DaemonCommand, to state: inout WillpowerState, after: TimeInterval) {
        _ = DaemonCore.apply(command, to: &state, now: now.addingTimeInterval(after))
        DaemonCore.tick(&state, now: now.addingTimeInterval(after), calendar: calendar)
    }

    @Test func unlockWaitsHalfAnHourAndTheScheduleStaysOff() {
        var state = blockedState()
        let block = state.activeBlocks[0]
        send(.requestEmergencyUnlock(blockId: block.id), to: &state, after: 0)
        send(.confirmEmergencyUnlock(blockId: block.id), to: &state, after: 1_799)
        #expect(state.activeBlocks == [block])
        send(.confirmEmergencyUnlock(blockId: block.id), to: &state, after: 1_800)
        #expect(state.activeBlocks.isEmpty)
        send(.adoptBlock(block), to: &state, after: 1_900)
        #expect(state.activeBlocks.isEmpty)
        #expect(EmergencyUnlock.availability(in: state, now: now.addingTimeInterval(1_900)) == .usedUntil(now.addingTimeInterval(1_800 + 604_800)))

        // The next window starts a new block, and a second unlock has to wait a week.
        DaemonCore.tick(&state, now: now.addingTimeInterval(86_400), calendar: calendar)
        #expect(state.activeBlocks.count == 1)
        send(.requestEmergencyUnlock(blockId: state.activeBlocks[0].id), to: &state, after: 86_400)
        #expect(state.emergencyRequest == nil)
    }

    @Test(arguments: [0, 60, 2_700, 86_400]) func theUserPicksTheWait(wait: Int) {
        let list = BlocklistConfig(name: "A", domains: ["a.com"])
        var state = WillpowerState(blocklists: [list])
        state.emergencyUnlockEnabled = true
        send(.setEmergencyUnlockWait(seconds: wait), to: &state, after: 0)
        #expect(state.emergencyUnlockWait == wait)
        let block = ActiveBlock(list: list, reason: .manualActivation, startedAt: now, expiresAt: now + 200_000, isLocked: true)
        state.activeBlocks = [block]
        send(.requestEmergencyUnlock(blockId: block.id), to: &state, after: 0)
        if wait > 0 { send(.confirmEmergencyUnlock(blockId: block.id), to: &state, after: TimeInterval(wait - 1)) }
        #expect(state.activeBlocks == [block])
        send(.confirmEmergencyUnlock(blockId: block.id), to: &state, after: TimeInterval(wait))
        #expect(state.activeBlocks.isEmpty && state.emergencyUnlocks == [now + TimeInterval(wait)])
    }

    @Test func theWaitStaysWithinItsLimits() throws {
        var state = WillpowerState()
        send(.setEmergencyUnlockWait(seconds: .max), to: &state, after: 0)
        #expect(state.emergencyUnlockWait == 86_400)
        send(.setEmergencyUnlockWait(seconds: -5), to: &state, after: 0)
        #expect(state.emergencyUnlockWait == 0)

        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        for (saved, loaded) in [(-60, 0), (1_000_000, 86_400), (nil, 1_800)] as [(Int?, Int)] {
            json["emergencyUnlockWait"] = saved
            #expect(try JSONDecoder().decode(WillpowerState.self, from: JSONSerialization.data(withJSONObject: json)).emergencyUnlockWait == loaded)
        }
    }

    @Test func shorteningTheWaitDuringALockedBlockWaitsForItsEnd() {
        let list = BlocklistConfig(name: "A", domains: ["a.com"])
        let block = ActiveBlock(list: list, reason: .manualActivation, startedAt: now, expiresAt: now + 7_200, isLocked: true)
        var state = WillpowerState(blocklists: [list], activeBlocks: [block])
        state.emergencyUnlockEnabled = true
        send(.setEmergencyUnlockWait(seconds: 0), to: &state, after: 10)
        #expect(state.emergencyUnlockWait == 1_800)
        // Off and on again is no way around it, and neither is extending the block.
        send(.setEmergencyUnlockEnabled(isEnabled: false), to: &state, after: 20)
        send(.setEmergencyUnlockWait(seconds: 0), to: &state, after: 30)
        send(.setEmergencyUnlockEnabled(isEnabled: true), to: &state, after: 40)
        send(.extendBlock(blocklistId: list.id, until: now + 9_000), to: &state, after: 50)
        #expect(state.pendingChanges.map(\.appliesAt) == [now + 9_000, now + 9_000])
        DaemonCore.tick(&state, now: now + 7_200, calendar: calendar)
        #expect(state.emergencyUnlockWait == 1_800 && !state.emergencyUnlockEnabled)
        DaemonCore.tick(&state, now: now + 9_000, calendar: calendar)
        #expect(state.emergencyUnlockWait == 0 && state.emergencyUnlockEnabled)
    }

    @Test func aLongerWaitCountsAtOnceButNotForAnOpenRequest() {
        var state = blockedState()
        let block = state.activeBlocks[0]
        send(.requestEmergencyUnlock(blockId: block.id), to: &state, after: 0)
        send(.setEmergencyUnlockWait(seconds: 3_600), to: &state, after: 60)
        #expect(state.emergencyUnlockWait == 3_600 && state.emergencyRequest?.opensAt == now + 1_800)
        send(.cancelEmergencyUnlock, to: &state, after: 120)
        send(.requestEmergencyUnlock(blockId: block.id), to: &state, after: 180)
        #expect(state.emergencyRequest?.opensAt == now + 180 + 3_600)
    }

    @Test func anUnconfirmedRequestLapsesForFree() {
        var state = blockedState()
        let block = state.activeBlocks[0]
        send(.requestEmergencyUnlock(blockId: block.id), to: &state, after: 0)
        send(.confirmEmergencyUnlock(blockId: block.id), to: &state, after: 2_400)
        #expect(state.activeBlocks == [block])
        #expect(state.emergencyRequest == nil)
        #expect(EmergencyUnlock.availability(in: state, now: now.addingTimeInterval(2_400)) == .available)
    }

    @Test func turningTheExitBackOnWaitsForTheBlock() {
        var state = blockedState()
        let end = state.activeBlocks[0].expiresAt!
        send(.setEmergencyUnlockEnabled(isEnabled: false), to: &state, after: 0)
        send(.setEmergencyUnlockEnabled(isEnabled: true), to: &state, after: 10)
        #expect(!state.emergencyUnlockEnabled)
        #expect(state.pendingChanges.map(\.appliesAt) == [end])
        send(.requestEmergencyUnlock(blockId: state.activeBlocks[0].id), to: &state, after: 20)
        #expect(state.emergencyRequest == nil)
    }

    @Test func extendingTheBlockKeepsTheExitOffUntilItsNewEnd() {
        let list = BlocklistConfig(name: "A", domains: ["a.com"])
        let block = ActiveBlock(list: list, reason: .manualActivation, startedAt: now, expiresAt: now.addingTimeInterval(3_600), isLocked: true)
        var state = WillpowerState(blocklists: [list], activeBlocks: [block])
        send(.setEmergencyUnlockEnabled(isEnabled: true), to: &state, after: 10)
        send(.extendBlock(blocklistId: list.id, until: now.addingTimeInterval(7_200)), to: &state, after: 20)
        #expect(state.pendingChanges.map(\.appliesAt) == [now.addingTimeInterval(7_200)])
        DaemonCore.tick(&state, now: now.addingTimeInterval(3_600), calendar: calendar)
        #expect(!state.emergencyUnlockEnabled)
        DaemonCore.tick(&state, now: now.addingTimeInterval(7_200), calendar: calendar)
        #expect(state.emergencyUnlockEnabled)
    }

    @Test func aBlockStartedAfterTheRequestDoesNotDelayTheExit() {
        let lists = [BlocklistConfig(name: "A", domains: ["a.com"]), BlocklistConfig(name: "B", domains: ["b.com"])]
        let block = ActiveBlock(list: lists[0], reason: .manualActivation, startedAt: now, expiresAt: now.addingTimeInterval(3_600), isLocked: true)
        var state = WillpowerState(blocklists: lists, activeBlocks: [block])
        send(.setEmergencyUnlockEnabled(isEnabled: true), to: &state, after: 10)
        send(.activateBlocklist(blocklistId: lists[1].id, trigger: .timeBased(TimeBasedTrigger(durationSeconds: 86_400)), isLocked: true), to: &state, after: 20)
        DaemonCore.tick(&state, now: now.addingTimeInterval(3_600), calendar: calendar)
        #expect(state.emergencyUnlockEnabled)
    }
}
