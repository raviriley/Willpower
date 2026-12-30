import Foundation
import Testing
@testable import WillpowerKit

struct ScheduleDraftTests {
    private let calendar = TrustedClock.calendar(timeZone: "UTC")
    private let now = Date(timeIntervalSince1970: 1_800_000_000) // Friday, 08:00 UTC

    private func window(_ startHour: Int, _ endHour: Int) -> ScheduleBasedTrigger.ScheduleWindow {
        .init(startHour: startHour, startMinute: 0, endHour: endHour, endMinute: 0, weekdays: [6])
    }

    private func draft(_ startHour: Int, _ endHour: Int, editing trigger: TriggerConfig? = nil) -> ScheduleDraft {
        var draft = trigger.map(ScheduleDraft.init) ?? ScheduleDraft()
        draft.window = window(startHour, endHour)
        return draft
    }

    private func list(_ windows: [ScheduleBasedTrigger.ScheduleWindow] = []) -> BlocklistConfig {
        BlocklistConfig(name: "List", domains: ["example.com"],
                        triggers: windows.isEmpty ? [] : [.scheduleBased(ScheduleBasedTrigger(windows: windows))])
    }

    private func lockEnd(_ schedule: ScheduleDraft, in list: BlocklistConfig, endsAfter seconds: TimeInterval? = nil, isLocked: Bool = true) -> Date? {
        let blocks = seconds.map { [ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now, expiresAt: now + $0, isLocked: isLocked)] } ?? []
        return WillpowerState(blocklists: [list], activeBlocks: blocks).lockEnd(saving: schedule, in: list, now: now, calendar: calendar)
    }

    @Test func aScheduleThatCoversNowSaysWhenItsLockEnds() {
        #expect(lockEnd(draft(7, 10), in: list()) == now + 7_200)
        #expect(lockEnd(draft(9, 17), in: list()) == nil)

        var off = draft(7, 10)
        off.isEnabled = false
        #expect(lockEnd(off, in: list()) == nil)
        #expect(lockEnd(draft(7, 10), in: BlocklistConfig(name: "Empty", domains: [])) == nil)
    }

    @Test func aRunningLockCountsOnlyWhenTheScheduleOutlastsIt() {
        #expect(lockEnd(draft(7, 10), in: list(), endsAfter: 3_600) == now + 7_200)
        #expect(lockEnd(draft(7, 10), in: list(), endsAfter: 7_200) == nil)
        #expect(lockEnd(draft(7, 10), in: list(), endsAfter: 9_000, isLocked: false) == now + 7_200)
    }

    @Test func aScheduleSavedUnchangedLocksNothingNew() {
        let list = list([window(7, 10), window(9, 17)])
        #expect(lockEnd(ScheduleDraft(list.triggers[0]), in: list, endsAfter: 7_200) == nil)
    }

    @Test(arguments: [0, 86_400]) func theLockEndsWhenTheEditorSaidItWould(commitmentDelay: Int) throws {
        let oneWindow = list([window(9, 17)])
        let twoWindows = list([window(18, 20), window(9, 17)])
        for list in [oneWindow, twoWindows] {
            var state = WillpowerState(blocklists: [list], commitmentDelay: commitmentDelay)
            let schedule = draft(7, 10, editing: list.triggers[0])
            let promised = try #require(state.lockEnd(saving: schedule, in: list, now: now, calendar: calendar))

            var edited = list
            edited.save(schedule)
            _ = DaemonCore.apply(.updateBlocklists([edited]), to: &state, now: now)
            var end = now
            for _ in 0..<4 {
                DaemonCore.tick(&state, now: end, calendar: calendar)
                end = state.activeBlocks.first { $0.isHeld(at: end) }?.expiresAt ?? end
            }
            #expect(end == promised)
            #expect(end == now + (commitmentDelay == 0 && list == oneWindow ? 7_200 : 32_400))
        }
    }

    @Test func aScheduleThatNeverPausesStillGetsAnEnd() throws {
        var allDay = draft(0, 12)
        allDay.window.weekdays = Set(1...7)
        var otherHalf = window(12, 0)
        otherHalf.weekdays = Set(1...7)
        let end = try #require(lockEnd(allDay, in: list([otherHalf])))
        #expect(end >= now + 604_800)
    }

    @Test func savingKeepsTheOtherWindowsAndTheSwitch() throws {
        let night = ScheduleBasedTrigger.ScheduleWindow(startHour: 22, startMinute: 0, endHour: 6, endMinute: 0, weekdays: [2])
        let day = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 17, endMinute: 0, weekdays: [2])
        let saved = TriggerConfig.scheduleBased(ScheduleBasedTrigger(windows: [day, night]), isEnabled: false)
        var list = BlocklistConfig(name: "List", domains: ["example.com"], triggers: [saved])

        var edited = ScheduleDraft(saved)
        edited.window.endHour = 15
        list.save(edited)
        #expect(list.triggers.count == 1)
        #expect(list.triggers[0].scheduleBased?.windows.map(\.endHour) == [15, 6])
        #expect(!list.triggers[0].isEnabled)

        list.save(ScheduleDraft())
        #expect(list.triggers.count == 2)
    }

    @Test func aScheduleNeedsADayAndTwoDifferentTimes() {
        #expect(draft(9, 17).isValid)
        #expect(!draft(9, 9).isValid)
        var noDays = draft(9, 17)
        noDays.window.weekdays = []
        #expect(!noDays.isValid)
        #expect(draft(22, 6).endsNextDay)
        #expect(!draft(9, 17).endsNextDay)
    }
}
