import Foundation
import Testing
@testable import WillpowerKit

struct TrustedClockTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let home = "America/Los_Angeles"

    private func reading(wall: TimeInterval, uptime: TimeInterval, boot: String = "a", zone: String? = nil) -> ClockReading {
        ClockReading(wall: start.addingTimeInterval(wall), uptime: uptime, bootID: boot, timeZone: zone ?? home)
    }

    private var verified: ClockAnchor {
        TrustedClock.advance(nil, reading: reading(wall: 0, uptime: 100), network: start)
    }

    @Test(arguments: [86_400.0, -86_400.0, 3_600.0])
    func changingTheClockDoesNotMoveTrustedTime(jump: TimeInterval) {
        let next = TrustedClock.advance(verified, reading: reading(wall: jump + 5, uptime: 105))
        #expect(next.trusted == start.addingTimeInterval(5))
    }

    @Test func manySmallClockChangesGainAlmostNothing() {
        var anchor = verified
        // Thirty seconds forward every five seconds for an hour.
        for step in 1...720 {
            let elapsed = Double(step) * 5
            let gained = anchor.trusted.timeIntervalSince(start) - (elapsed - 5)
            anchor = TrustedClock.advance(anchor, reading: reading(wall: elapsed + gained + 30, uptime: 100 + elapsed))
        }
        #expect(anchor.trusted.timeIntervalSince(start) - 3_600 <= 18.1)
    }

    @Test func smallDriftIsAbsorbed() {
        var anchor = verified
        for step in 1...200 {
            anchor = TrustedClock.advance(anchor, reading: reading(wall: Double(step) * 5 + 2, uptime: 100 + Double(step) * 5))
        }
        #expect(abs(anchor.trusted.timeIntervalSince(start) - 1_002) < 0.1)
    }

    @Test func movingTheClockWhileOffWaitsForTheNetwork() {
        let rebooted = TrustedClock.advance(verified, reading: reading(wall: 604_800, uptime: 20, boot: "b"))
        #expect(rebooted.trusted == start.addingTimeInterval(20))
        #expect(!rebooted.isVerified)

        let truth = start.addingTimeInterval(7_200)
        let confirmed = TrustedClock.advance(rebooted, reading: reading(wall: 604_805, uptime: 25, boot: "b"), network: truth)
        #expect(confirmed.trusted == truth)
        #expect(confirmed.isVerified)
    }

    /// The Mac was off for ten hours and starts without a network, so trusted time runs ten hours late.
    private func restartedOffline() -> WillpowerState {
        var state = WillpowerState()
        _ = state.advanceClock(reading: reading(wall: 0, uptime: 100), network: start)
        _ = state.advanceClock(reading: reading(wall: 36_000, uptime: 20, boot: "b"))
        return state
    }

    private func reconnect(_ state: inout WillpowerState) -> Date {
        state.advanceClock(reading: reading(wall: 36_060, uptime: 80, boot: "b"), network: start.addingTimeInterval(36_060)).now
    }

    @Test func aBlockStartedWhileTheTimeWasUncertainKeepsItsLength() {
        var state = restartedOffline()
        let list = BlocklistConfig(name: "Games", domains: ["example.com"])
        state.blocklists = [list]
        let started = state.clock!.trusted
        _ = DaemonCore.apply(.activateBlocklist(blocklistId: list.id, trigger: .timeBased(TimeBasedTrigger(durationSeconds: 7_200)), isLocked: true), to: &state, now: started)
        let before = ActiveBlock(blocklistId: UUID(), domains: ["x.com"], mode: .block, startedAt: start.addingTimeInterval(-60),
                                 expiresAt: start.addingTimeInterval(3_600), reason: .manualActivation)
        state.activeBlocks.append(before)

        let now = reconnect(&state)
        #expect(state.activeBlocks[0].expiresAt == now.addingTimeInterval(7_200 - 60))
        // The time the Mac was off counts for a block that already ran.
        #expect(state.activeBlocks[1] == before)
    }

    @Test func aWaitRequestedWhileTheTimeWasUncertainIsNotShortened() {
        var state = restartedOffline()
        state.commitmentDelay = 86_400
        _ = DaemonCore.apply(.updateCommitmentDelay(seconds: 0), to: &state, now: state.clock!.trusted)
        let now = reconnect(&state)
        #expect(state.pendingChanges.map(\.appliesAt) == [now.addingTimeInterval(86_400 - 60)])
    }

    @Test func aFirstRunOnAWrongClockKeepsTheTimeLeft() {
        var state = WillpowerState()
        // The clock was set five hours ahead before Willpower ran for the first time.
        state.activeBlocks = [ActiveBlock(blocklistId: UUID(), domains: ["x.com"], mode: .block, startedAt: start.addingTimeInterval(18_000),
                                          expiresAt: start.addingTimeInterval(21_600), reason: .manualActivation)]
        _ = state.advanceClock(reading: reading(wall: 18_000, uptime: 100))
        let now = state.advanceClock(reading: reading(wall: 18_010, uptime: 110), network: start.addingTimeInterval(10)).now
        #expect(state.activeBlocks[0].expiresAt == now.addingTimeInterval(3_590))
        #expect(state.advanceClock(reading: reading(wall: 18_020, uptime: 120), network: start.addingTimeInterval(20)).correction == nil)
    }

    @Test func networkTimeCannotJumpAVerifiedClock() {
        let next = TrustedClock.advance(verified, reading: reading(wall: 5, uptime: 105), network: start.addingTimeInterval(86_400))
        #expect(next.trusted == start.addingTimeInterval(5))
    }

    @Test func newTimeZoneIsAdoptedAfterADay() {
        var anchor = TrustedClock.advance(verified, reading: reading(wall: 5, uptime: 105, zone: "Asia/Tokyo"))
        #expect(anchor.timeZone == home)
        anchor = TrustedClock.advance(anchor, reading: reading(wall: 86_000, uptime: 86_100, zone: "Asia/Tokyo"))
        #expect(anchor.timeZone == home)
        anchor = TrustedClock.advance(anchor, reading: reading(wall: 86_406, uptime: 86_506, zone: "Asia/Tokyo"))
        #expect(anchor.timeZone == "Asia/Tokyo")
        #expect(anchor.newTimeZone == nil)
    }

    @Test func aTimeZoneTheSystemFoundCountsAtOnce() {
        func automatic(_ zone: String, at seconds: TimeInterval, boot: String = "a") -> ClockReading {
            var reading = reading(wall: seconds, uptime: 100 + seconds, boot: boot, zone: zone)
            reading.isTimeZoneAutomatic = true
            return reading
        }
        var anchor = TrustedClock.advance(verified, reading: automatic(home, at: 5))
        let landed = automatic("Asia/Tokyo", at: 10)
        anchor = TrustedClock.advance(anchor, reading: landed)
        #expect(anchor.timeZone == "Asia/Tokyo" && anchor.newTimeZone == nil)
        #expect(TrustedClock.alternateContexts(anchor, reading: landed).isEmpty)
        // Also when the Mac was off during the flight.
        anchor = TrustedClock.advance(anchor, reading: automatic("Europe/London", at: 50_000, boot: "b"))
        #expect(anchor.timeZone == "Europe/London")
    }

    @Test func switchingTimeZonesBackRestartsTheDay() {
        var anchor = TrustedClock.advance(verified, reading: reading(wall: 5, uptime: 105, zone: "Asia/Tokyo"))
        anchor = TrustedClock.advance(anchor, reading: reading(wall: 80_000, uptime: 80_100))
        #expect(anchor.newTimeZone == nil)
        anchor = TrustedClock.advance(anchor, reading: reading(wall: 90_000, uptime: 90_100, zone: "Asia/Tokyo"))
        #expect(anchor.timeZone == home)
    }

    @Test func parsesHTTPDates() {
        #expect(NetworkClock.parse("Fri, 25 Dec 2026 08:49:37 GMT") == Date(timeIntervalSince1970: 1_798_188_577))
        #expect(NetworkClock.parse("yesterday") == nil)
    }

    // MARK: Schedules under a clock in doubt

    private func workdayList() -> BlocklistConfig {
        let window = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 17, endMinute: 0, weekdays: ScheduleBasedTrigger.ScheduleWindow.everyday)
        return BlocklistConfig(name: "Work", domains: ["example.com"], triggers: [.scheduleBased(ScheduleBasedTrigger(windows: [window]))])
    }

    private func date(_ hour: Int, _ minute: Int = 0) -> Date {
        TrustedClock.calendar(timeZone: home).date(from: DateComponents(year: 2026, month: 1, day: 5, hour: hour, minute: minute))!
    }

    @Test func changingTheTimeZoneCannotSkipASchedule() {
        var state = WillpowerState(blocklists: [workdayList()])
        let now = date(10)
        let tokyo = ScheduleContext(now: now, calendar: TrustedClock.calendar(timeZone: "Asia/Tokyo"))
        DaemonCore.tick(&state, now: now, calendar: TrustedClock.calendar(timeZone: home), alternates: [tokyo])
        #expect(state.activeBlocks.first?.expiresAt == date(17))
    }

    @Test func anotherReadingStartsAScheduleForTheTimeItHasLeft() {
        var state = WillpowerState(blocklists: [workdayList()])
        // Trusted time lags after an offline restart, while the system clock says 16:00.
        let now = date(2)
        let system = ScheduleContext(now: date(16), calendar: TrustedClock.calendar(timeZone: home))
        DaemonCore.tick(&state, now: now, calendar: TrustedClock.calendar(timeZone: home), alternates: [system])
        #expect(state.activeBlocks.first?.expiresAt == date(3))
    }
}
