import Foundation
import Testing
@testable import WillpowerKit

/// One test for each way around a block that a review found.
struct BypassTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400

    private func block(_ list: BlocklistConfig, for duration: TimeInterval, startedAt: Date? = nil, isLocked: Bool = true) -> ActiveBlock {
        ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: startedAt ?? now, expiresAt: now.addingTimeInterval(duration), isLocked: isLocked)
    }

    private func reading(_ wall: Date, uptime: TimeInterval, boot: String = "a", zone: String = "America/Los_Angeles") -> ClockReading {
        ClockReading(wall: wall, uptime: uptime, bootID: boot, timeZone: zone)
    }

    // MARK: Allowlists

    private func start(_ list: BlocklistConfig, isLocked: Bool, in state: inout WillpowerState, at time: Date) {
        _ = DaemonCore.apply(.activateBlocklist(blocklistId: list.id, trigger: .timeBased(TimeBasedTrigger(durationSeconds: 3_600)),
                                                isLocked: isLocked, isLocalOnly: nil), to: &state, now: time)
    }

    private func allowed(_ state: WillpowerState, at time: Date) -> Set<String> {
        DaemonCore.enforcementTargets(for: state, now: time).allowedDomains
    }

    @Test func aNewAllowlistCannotOpenSitesDuringALockedOne() {
        let work = BlocklistConfig(name: "Work", domains: ["docs.com"], mode: .allow)
        let mail = BlocklistConfig(name: "Mail", domains: ["mail.com"], mode: .allow)
        var state = WillpowerState(blocklists: [work, mail])
        start(work, isLocked: true, in: &state, at: now)

        // A list made during the lock opens nothing. One that existed opens what it had.
        var editedMail = mail
        editedMail.domains.append("reddit.com")
        let escape = BlocklistConfig(name: "Escape", domains: ["reddit.com", "docs.com"], mode: .allow)
        _ = DaemonCore.apply(.updateBlocklists([work, editedMail, escape]), to: &state, now: now.addingTimeInterval(10))
        #expect(DaemonCore.closedSiteCount(starting: escape, running: state.activeBlocks, now: now.addingTimeInterval(10)) == 1)
        start(escape, isLocked: true, in: &state, at: now.addingTimeInterval(10))
        start(editedMail, isLocked: false, in: &state, at: now.addingTimeInterval(10))
        #expect(allowed(state, at: now.addingTimeInterval(10)) == ["docs.com", "mail.com"])

        // Editing it while it runs does not help, and neither does saving and loading the state.
        editedMail.domains.append("news.com")
        _ = DaemonCore.apply(.updateBlocklists([work, editedMail, escape]), to: &state, now: now.addingTimeInterval(20))
        #expect(allowed(state, at: now.addingTimeInterval(20)) == ["docs.com", "mail.com"])
        let loaded = try? JSONDecoder().decode(WillpowerState.self, from: JSONEncoder().encode(state))
        #expect(loaded.map { allowed($0, at: now.addingTimeInterval(20)) } == ["docs.com", "mail.com"])

        // When the first lock ends, only the second one still counts. It began before news.com was added.
        #expect(allowed(state, at: now.addingTimeInterval(3_605)) == ["reddit.com", "docs.com", "mail.com"])
    }

    @Test func anAllowlistThatRanBeforeTheLockKeepsItsAdditionSetting() {
        var mail = BlocklistConfig(name: "Mail", domains: ["mail.com"], mode: .allow)
        let work = BlocklistConfig(name: "Work", domains: ["docs.com"], mode: .allow)
        var state = WillpowerState(blocklists: [mail, work])
        start(mail, isLocked: false, in: &state, at: now)
        start(work, isLocked: true, in: &state, at: now.addingTimeInterval(1))
        mail.domains.append("calendar.com")
        _ = DaemonCore.apply(.updateBlocklists([mail, work]), to: &state, now: now.addingTimeInterval(2))
        #expect(allowed(state, at: now.addingTimeInterval(2)) == ["docs.com", "mail.com", "calendar.com"])
    }

    @Test func anAllowlistFromAnotherDeviceCannotOpenSitesEither() {
        let work = BlocklistConfig(name: "Work", domains: ["docs.com"], mode: .allow)
        let escape = BlocklistConfig(name: "Escape", domains: ["reddit.com"], mode: .allow)
        var state = WillpowerState(blocklists: [work])
        start(work, isLocked: true, in: &state, at: now)
        _ = DaemonCore.apply(.adoptBlock(block(escape, for: 600, startedAt: now.addingTimeInterval(5))), to: &state, now: now.addingTimeInterval(6))
        #expect(state.activeBlocks.count == 2)
        #expect(allowed(state, at: now.addingTimeInterval(6)) == ["docs.com"])
    }

    @Test(arguments: [("reddit.com", "reddit.com"), ("reddit.com", "old.reddit.com"), ("example.com", "docs.example.com"),
                      ("twitter.com", "x.com"), ("youtube.com", "youtu.be")])
    func aBlocklistWinsOverAnAllowlist(blocked: String, allowed site: String) {
        let blocks = [block(BlocklistConfig(name: "Block", domains: [blocked]), for: 60),
                      block(BlocklistConfig(name: "Allow", domains: [site, "docs.com"], mode: .allow), for: 60)]
        #expect(allowed(WillpowerState(activeBlocks: blocks), at: now) == ["docs.com"])
    }

    @Test func aBlockedKeywordWinsOverAnAllowlist() {
        let blocks = [block(BlocklistConfig(name: "Block", domains: [], keywords: ["poker"]), for: 60),
                      block(BlocklistConfig(name: "Allow", domains: ["poker.com", "docs.com"], mode: .allow), for: 60)]
        #expect(allowed(WillpowerState(activeBlocks: blocks), at: now) == ["docs.com"])
    }

    @Test func anAllowlistCannotOpenAdultSites() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try "# Adult sites\nadult.example\nother.example\n".write(to: file, atomically: true, encoding: .utf8)
        var targets = EnforcementTargets(allowedDomains: ["adult.example", "www.adult.example", "notadult.example", "docs.com"],
                                         isAllowListActive: true, blocksAdultContent: true)
        targets.closeAdultSites(listedIn: file)
        #expect(targets.allowedDomains == ["notadult.example", "docs.com"])
    }

    @Test func screenTimeDoesNotOpenABlockedSubdomain() {
        #expect(SiteCatalog.screenTimeDomains(allowing: ["google.com", "github.com"], blocking: ["docs.google.com"]) == ["github.com"])
        #expect(SiteCatalog.screenTimeDomains(allowing: ["google.com"], blocking: ["www.google.com"]).isEmpty)
        #expect(SiteCatalog.screenTimeDomains(allowing: ["google.com"], blocking: ["youtube.com"]) == ["google.com"])
        // Sign-in sites are never blocked, so listing one does not close the site around it.
        #expect(SiteCatalog.screenTimeDomains(allowing: ["youtube.com"], blocking: ["accounts.youtube.com"]) == ["youtube.com"])
    }

    @Test func strictModeStaysOnUntilTheBlockEnds() {
        var list = BlocklistConfig(name: "Work", domains: ["docs.com"], mode: .allow)
        var state = WillpowerState(blocklists: [list])
        start(list, isLocked: true, in: &state, at: now)
        func update(_ time: Date, _ edit: (inout BlocklistConfig) -> Void) {
            edit(&list)
            _ = DaemonCore.apply(.updateBlocklists([list]), to: &state, now: time)
        }
        // A new list opens what the user forgot at once.
        update(now + 10) { $0.domains.append("mail.com") }
        #expect(allowed(state, at: now + 10) == ["docs.com", "mail.com"])
        // Strict from here on. The site added together with the switch was still allowed.
        update(now + 20) { $0.isStrict = true; $0.domains.append("wiki.com") }
        update(now + 30) { $0.domains.append("reddit.com") }
        #expect(allowed(state, at: now + 30) == ["docs.com", "mail.com", "wiki.com"])
        update(now + 40) { $0.isStrict = false }
        update(now + 50) { $0.domains.append("news.com") }
        #expect(allowed(state, at: now + 50) == ["docs.com", "mail.com", "wiki.com"])
        // The next block has everything.
        DaemonCore.tick(&state, now: now + 3_600, calendar: TrustedClock.calendar(timeZone: "UTC"))
        start(list, isLocked: true, in: &state, at: now + 3_700)
        #expect(allowed(state, at: now + 3_700).count == 5)
    }

    @Test func joiningAStrictBlockMakesTheRunningOneStrict() {
        var list = BlocklistConfig(name: "Work", domains: ["docs.com"], mode: .allow)
        var state = WillpowerState(blocklists: [list])
        start(list, isLocked: true, in: &state, at: now)
        var strict = list
        strict.isStrict = true
        _ = DaemonCore.apply(.adoptBlock(block(strict, for: day)), to: &state, now: now + 10)
        list.domains.append("reddit.com")
        _ = DaemonCore.apply(.updateBlocklists([list]), to: &state, now: now + 20)
        #expect(allowed(state, at: now + 20) == ["docs.com"])
    }

    // MARK: Emergency unlock

    private func unlocked(_ block: ActiveBlock, list: BlocklistConfig) -> WillpowerState {
        var state = WillpowerState(blocklists: [list], activeBlocks: [block])
        state.emergencyUnlockEnabled = true
        _ = DaemonCore.apply(.requestEmergencyUnlock(blockId: block.id), to: &state, now: now)
        _ = DaemonCore.apply(.confirmEmergencyUnlock(blockId: block.id), to: &state, now: now.addingTimeInterval(1_800))
        return state
    }

    @Test func extendingABlockBeforeAnUnlockDoesNotSilenceItsScheduleForWeeks() {
        let window = ScheduleBasedTrigger.ScheduleWindow(startHour: 0, startMinute: 0, endHour: 23, endMinute: 59, weekdays: ScheduleBasedTrigger.ScheduleWindow.everyday)
        let list = BlocklistConfig(name: "Games", domains: ["a.com"], triggers: [.scheduleBased(ScheduleBasedTrigger(windows: [window]))])
        var state = unlocked(block(list, for: 30 * day), list: list)
        #expect(state.activeBlocks.isEmpty)
        let calendar = TrustedClock.calendar(timeZone: "UTC")
        DaemonCore.tick(&state, now: now.addingTimeInterval(3_600), calendar: calendar)
        #expect(state.activeBlocks.isEmpty)
        DaemonCore.tick(&state, now: now.addingTimeInterval(1_800 + day), calendar: calendar)
        #expect(state.activeBlocks.count == 1)
    }

    @Test func syncDoesNotUndoAnUnlock() {
        let list = BlocklistConfig(name: "Games", domains: ["a.com"])
        var state = unlocked(block(list, for: day), list: list)
        let later = now.addingTimeInterval(1_900)
        // The phone started its own block on the same list before the unlock.
        let older = block(list, for: day)
        #expect(SyncSnapshot(blocks: [older]).blockCommands(for: state, ended: [], now: later).isEmpty)
        _ = DaemonCore.apply(.adoptBlock(older), to: &state, now: later)
        #expect(state.activeBlocks.isEmpty)
        // One started afterwards is a new decision.
        _ = DaemonCore.apply(.adoptBlock(block(list, for: day, startedAt: later)), to: &state, now: later)
        #expect(state.activeBlocks.count == 1)
    }

    /// Two devices that both run the block, and what the second one does after the first confirmed an unlock.
    private func hearOfUnlock(_ state: WillpowerState, on other: inout WillpowerState, at time: Date) {
        var ledger = SyncLedger()
        ledger.record(SyncSnapshot(blocks: SyncSnapshot.shareable(other.activeBlocks)), now: now)
        ledger.record(SyncSnapshot(blocks: SyncSnapshot.shareable(state.activeBlocks), unlocks: state.releases), now: time)
        for command in ledger.snapshot().blockCommands(for: other, ended: ledger.endedBlocks, now: time) {
            _ = DaemonCore.apply(command, to: &other, now: time)
        }
        #expect(ledger.snapshot().blockCommands(for: other, ended: ledger.endedBlocks, now: time).isEmpty)
    }

    @Test func anUnlockEndsTheBlockOnEveryDeviceAndCountsForAll() {
        let list = BlocklistConfig(name: "Games", domains: ["a.com"])
        let shared = block(list, for: 3 * day)
        let later = now + 1_860
        let mac = unlocked(shared, list: list)
        var phone = WillpowerState(blocklists: [list], activeBlocks: [shared])
        phone.emergencyUnlockEnabled = true
        _ = DaemonCore.apply(.requestEmergencyUnlock(blockId: shared.id), to: &phone, now: now + 600)
        hearOfUnlock(mac, on: &phone, at: later)
        #expect(phone.activeBlocks.isEmpty && phone.emergencyRequest == nil)
        #expect(EmergencyUnlock.availability(in: phone, now: later) == .usedUntil(now + 1_800 + 604_800))
        #expect(EmergencyUnlock.availability(in: phone, now: later) == EmergencyUnlock.availability(in: mac, now: later))

        // A device that was off for two days ends its copy too, and nothing brings the block back.
        var ipad = WillpowerState(blocklists: [list], activeBlocks: [shared])
        ipad.emergencyUnlockEnabled = true
        hearOfUnlock(mac, on: &ipad, at: now + 2 * day)
        #expect(ipad.activeBlocks.isEmpty)
    }

    @Test func anUnlockEndsTheSameScheduleOnEveryDevice() {
        let window = ScheduleBasedTrigger.ScheduleWindow(startHour: 0, startMinute: 0, endHour: 23, endMinute: 59, weekdays: ScheduleBasedTrigger.ScheduleWindow.everyday)
        let list = BlocklistConfig(name: "Games", domains: ["a.com"], triggers: [.scheduleBased(ScheduleBasedTrigger(windows: [window]))])
        let calendar = TrustedClock.calendar(timeZone: "America/Los_Angeles")
        let scheduled = DaemonCore.evaluateTriggers(state: WillpowerState(blocklists: [list]), triggerEvaluator: TriggerEvaluator(), now: now, calendar: calendar)
        let mac = unlocked(scheduled.activeBlocks[0], list: list)
        // This phone was off, and started the schedule by itself after the unlock.
        let later = now + 3_600
        var phone = WillpowerState(blocklists: [list])
        phone.emergencyUnlockEnabled = true
        DaemonCore.tick(&phone, now: later, calendar: calendar)
        #expect(phone.activeBlocks.count == 1)
        hearOfUnlock(mac, on: &phone, at: later)
        DaemonCore.tick(&phone, now: later + 5, calendar: calendar)
        #expect(phone.activeBlocks.isEmpty)
    }

    @Test func aSecondUnlockInTheSameWeekEndsNothingOnOtherDevices() {
        let list = BlocklistConfig(name: "Evenings", domains: ["reddit.com"])
        let shared = block(list, for: 3 * day)
        // The Mac used its unlock while it was offline, so the phone could use one too.
        var mac = WillpowerState(blocklists: [list], activeBlocks: [shared])
        mac.emergencyUnlockEnabled = true
        mac.emergencyUnlocks = [now + 600]
        hearOfUnlock(unlocked(shared, list: list), on: &mac, at: now + 3_600)
        #expect(mac.activeBlocks == [shared])
        #expect(EmergencyUnlock.availability(in: mac, now: now + 3_600) == .usedUntil(now + 1_800 + 604_800))
    }

    @Test func anUnlockElsewhereDoesNotOpenADeviceThatHasTheExitOff() {
        let list = BlocklistConfig(name: "Games", domains: ["a.com"])
        let shared = block(list, for: day)
        var phone = WillpowerState(blocklists: [list], activeBlocks: [shared])
        hearOfUnlock(unlocked(shared, list: list), on: &phone, at: now + 1_860)
        #expect(phone.activeBlocks == [shared])
        // It still uses up the week.
        phone.activeBlocks = []
        _ = DaemonCore.apply(.setEmergencyUnlockEnabled(isEnabled: true), to: &phone, now: now + 1_900)
        #expect(EmergencyUnlock.availability(in: phone, now: now + 1_900) == .usedUntil(now + 1_800 + 604_800))
    }

    @Test func aShorterWaitElsewhereDoesNotOpenADeviceWithALongerOne() {
        let list = BlocklistConfig(name: "Games", domains: ["a.com"])
        let shared = block(list, for: day)
        var mac = WillpowerState(blocklists: [list], activeBlocks: [shared])
        mac.emergencyUnlockEnabled = true
        mac.emergencyUnlockWait = 3_600
        // The phone was offline when the block started, so nothing held back its new wait.
        var phone = WillpowerState(blocklists: [list])
        phone.emergencyUnlockEnabled = true
        _ = DaemonCore.apply(.setEmergencyUnlockWait(seconds: 0), to: &phone, now: now + 60)
        for command in [.adoptBlock(shared), .requestEmergencyUnlock(blockId: shared.id), .confirmEmergencyUnlock(blockId: shared.id)] as [DaemonCommand] {
            _ = DaemonCore.apply(command, to: &phone, now: now + 120)
        }
        #expect(phone.emergencyUnlockWait == 0 && phone.activeBlocks.isEmpty)
        hearOfUnlock(phone, on: &mac, at: now + 180)
        #expect(mac.activeBlocks == [shared])
        #expect(EmergencyUnlock.availability(in: mac, now: now + 180) == .usedUntil(now + 120 + 604_800))
    }

    /// 2.0.0 does not say how long the user waited, but it was always half an hour.
    @Test(arguments: [(1_800, true), (1_801, false)]) func anUnlockFromAnOlderVersionCountsAsHalfAnHour(wait: Int, ends: Bool) {
        let list = BlocklistConfig(name: "Games", domains: ["a.com"])
        let shared = block(list, for: day)
        var phone = unlocked(shared, list: list)
        #expect(phone.releases.map(\.waited) == [1_800])
        phone.releases[0].waited = nil
        var mac = WillpowerState(blocklists: [list], activeBlocks: [shared])
        mac.emergencyUnlockEnabled = true
        mac.emergencyUnlockWait = wait
        hearOfUnlock(phone, on: &mac, at: now + 1_860)
        #expect(mac.activeBlocks.isEmpty == ends)
    }

    @Test func blocksLimitedToOneDeviceKeepTheirOwnEnd() {
        let list = BlocklistConfig(name: "Games", domains: ["a.com"])
        var macOnly = block(list, for: day), phoneOnly = block(list, for: day)
        macOnly.isLocalOnly = true
        phoneOnly.isLocalOnly = true
        let shared = block(list, for: day)
        for (used, kept) in [(macOnly, shared), (shared, phoneOnly)] {
            var phone = WillpowerState(blocklists: [list], activeBlocks: [kept])
            phone.emergencyUnlockEnabled = true
            hearOfUnlock(unlocked(used, list: list), on: &phone, at: now + 1_860)
            #expect(phone.activeBlocks == [kept])
            #expect(EmergencyUnlock.availability(in: phone, now: now + 1_860) == .usedUntil(now + 1_800 + 604_800))
        }
    }

    @Test func theExitIsOffUntilTheUserTurnsItOn() throws {
        #expect(!WillpowerState().emergencyUnlockEnabled && !SyncedSettings().emergencyUnlockEnabled)
        let list = BlocklistConfig(name: "Games", domains: ["a.com"])
        var state = WillpowerState(blocklists: [list], activeBlocks: [block(list, for: day)])
        _ = DaemonCore.apply(.requestEmergencyUnlock(blockId: state.activeBlocks[0].id), to: &state, now: now)
        #expect(state.emergencyRequest == nil)
        // State from 1.x has no such key.
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        for key in ["emergencyUnlockEnabled", "preventsAppDeletion", "allowlistsEnabled"] { json.removeValue(forKey: key) }
        let old = try JSONDecoder().decode(WillpowerState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(!old.emergencyUnlockEnabled && old.preventsAppDeletion && !old.allowlistsEnabled)
    }

    // MARK: Visit limits

    @Test func startingAListUnlockedDoesNotAvoidItsVisitLimit() {
        let list = BlocklistConfig(name: "News", domains: ["news.com"])
        let pattern = URLPattern(pattern: "news.com", associatedDomain: "news.com", blockAction: .activateBlocklist(blocklistId: list.id))
        var state = WillpowerState(blocklists: [list], independentTriggers: [IndependentTrigger(name: "News", urlPatterns: [pattern], maxVisits: 1, blockDurationSeconds: 3_600)],
                                   activeBlocks: [block(list, for: 60, isLocked: false)])
        _ = DaemonCore.apply(.reportVisit(patternId: pattern.id, url: "https://news.com"), to: &state, now: now)
        DaemonCore.tick(&state, now: now, calendar: TrustedClock.calendar(timeZone: "UTC"))
        #expect(state.activeBlocks.count == 1)
        #expect(state.activeBlocks[0].isLocked && state.activeBlocks[0].expiresAt == now.addingTimeInterval(3_600))
    }

    // MARK: Clock

    @Test func aTimeZoneChangeWaitsAsLongAsCommitment() {
        var state = WillpowerState(commitmentDelay: 604_800)
        _ = state.advanceClock(reading: reading(now, uptime: 100), network: now)
        for hours in stride(from: 1.0, through: 160, by: 1) {
            _ = state.advanceClock(reading: reading(now + hours * 3_600, uptime: 100 + hours * 3_600, zone: "Asia/Tokyo"))
        }
        #expect(state.clock?.timeZone == "America/Los_Angeles")
        _ = state.advanceClock(reading: reading(now + 170 * 3_600, uptime: 100 + 170 * 3_600, zone: "Asia/Tokyo"))
        #expect(state.clock?.timeZone == "Asia/Tokyo")
    }

    @Test func pickingATimeZoneAndThenTurningAutomaticOnIsNoShortcut() {
        var state = WillpowerState()
        func read(_ seconds: TimeInterval, _ zone: String, automatic: Bool) -> String? {
            var reading = reading(now + seconds, uptime: 100 + seconds, zone: zone)
            reading.isTimeZoneAutomatic = automatic
            _ = state.advanceClock(reading: reading)
            return state.clock?.timeZone
        }
        let home = "America/Los_Angeles"
        #expect(read(0, home, automatic: true) == home)
        #expect(read(5, home, automatic: false) == home)
        #expect(read(10, "Asia/Tokyo", automatic: false) == home)
        #expect(read(15, "Asia/Tokyo", automatic: true) == home)
        #expect(read(20, "Asia/Tokyo", automatic: true) == home)
        // What the system finds afterwards counts.
        #expect(read(25, "America/Denver", automatic: true) == "America/Denver")
        #expect(state.clock?.newTimeZone == nil)
        // On and changed within one pass.
        #expect(read(30, "America/Denver", automatic: false) == "America/Denver")
        #expect(read(35, "Asia/Tokyo", automatic: true) == "America/Denver")
    }

    @Test func timeSpentOffDoesNotCountTowardATimeZoneChangedAfterwards() {
        var state = WillpowerState()
        _ = state.advanceClock(reading: reading(now, uptime: 100), network: now)
        let on = now + 3 * day
        _ = state.advanceClock(reading: reading(on, uptime: 20, boot: "b", zone: "Asia/Tokyo"))
        _ = state.advanceClock(reading: reading(on + 60, uptime: 80, boot: "b", zone: "Asia/Tokyo"), network: on + 60)
        #expect(state.clock?.timeZone == "America/Los_Angeles")
    }

    @Test func aBlockFromAnOlderVersionIsNotCutShortByAWrongClock() {
        let old = block(BlocklistConfig(name: "A", domains: ["a.com"]), for: 21_600, startedAt: now - 3_600)
        var state = WillpowerState(activeBlocks: [old])
        _ = state.advanceClock(reading: reading(now + 18_000, uptime: 100))
        _ = state.advanceClock(reading: reading(now + 18_010, uptime: 110), network: now + 10)
        #expect(state.activeBlocks == [old])
    }

    @Test func cachedAnswersStillTellTheTime() {
        let fresh = NetworkClock.time(date: "Fri, 25 Dec 2026 09:24:45 GMT", age: nil)
        #expect(fresh != nil)
        #expect(NetworkClock.time(date: "Fri, 25 Dec 2026 02:24:45 GMT", age: "25200") == fresh)
    }

    @Test func theTimeSourcesCannotBeBlocked() {
        let names = EnforcementTargets(blockedDomains: ["apple.com", "captive.apple.com", "gstatic.com", "www.gstatic.com"]).hostNames
        #expect(names.isDisjoint(with: ["captive.apple.com", "www.gstatic.com"]))
        #expect(names.isSuperset(of: ["apple.com", "gstatic.com"]))
    }

    // MARK: Files

    @Test func aMissingAdultListIsTriedAgainAndReplacedByTheCopy() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hosts = folder.appending(path: "hosts"), shipped = folder.appending(path: "shipped.txt"), copy = folder.appending(path: "copy.txt")
        try "127.0.0.1\tlocalhost\n".write(to: hosts, atomically: true, encoding: .utf8)
        let manager = HostsManager(path: hosts.path, adultDomains: { AdultDomains.load(from: shipped, copy: copy, version: "2.0") })

        #expect(throws: HostsManager.HostsError.self) { try manager.apply(names: ["a.com"], blocksAdultContent: true) }
        #expect(try String(contentsOf: hosts, encoding: .utf8).contains("0.0.0.0 a.com\n"))
        try "# comment\nadult.example\n".write(to: shipped, atomically: true, encoding: .utf8)
        #expect(try manager.apply(names: ["a.com"], blocksAdultContent: true))
        #expect(try String(contentsOf: hosts, encoding: .utf8).contains("0.0.0.0 adult.example\n"))

        try FileManager.default.removeItem(at: shipped)
        #expect(AdultDomains.load(from: shipped, copy: copy, version: "2.0") == ["adult.example"])
        #expect(AdultDomains.load(from: shipped, copy: copy, version: "2.1") == ["adult.example"])
    }

    @Test func editingTheAdultListInTheAppChangesNothingUntilAnUpdate() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let shipped = folder.appending(path: "shipped.txt"), copy = folder.appending(path: "copy.txt")
        try "a.example\nb.example\n".write(to: shipped, atomically: true, encoding: .utf8)
        #expect(AdultDomains.load(from: shipped, copy: copy, version: "2.0") == ["a.example", "b.example"])

        try "c.example\n".write(to: shipped, atomically: true, encoding: .utf8)
        #expect(AdultDomains.load(from: shipped, copy: copy, version: "2.0") == ["a.example", "b.example"])
        #expect(AdultDomains.matches(for: ["a.example"], in: copy) == ["a.example"])
        #expect(AdultDomains.load(from: shipped, copy: copy, version: "2.1") == ["c.example"])
    }

    @Test func onlyHostNamesReachTheHostsFile() {
        let section = HostsManager.section(names: [], adultDomains: ["root:*:0:0:System Administrator", "adult.example"])
        #expect(section == "## WILLPOWER-START\n0.0.0.0 adult.example\n:: adult.example\n## WILLPOWER-END\n")
    }

    @Test func theBackupDoesNotFollowALinkInPlaceOfTheState() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let base = folder.appending(path: "ipc").path
        let manager = IPCManager(role: .daemon, baseDirectory: base)
        try manager.saveState(WillpowerState(commitmentDelay: 3_600))
        let secret = folder.appending(path: "secret")
        try "secret".write(to: secret, atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(atPath: base + "/state.json")
        try FileManager.default.createSymbolicLink(atPath: base + "/state.json", withDestinationPath: secret.path)

        try manager.saveState(WillpowerState(), backupFirst: true)
        let backup = try String(contentsOfFile: base + "/state.json.backup", encoding: .utf8)
        #expect(backup.contains("3600") && !backup.contains("secret"))
    }

    @Test func aLinkInPlaceOfTheCommandsFolderIsRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let base = folder.appending(path: "ipc").path
        try IPCManager(role: .daemon, baseDirectory: base).saveState(WillpowerState(commitmentDelay: 604_800))
        try FileManager.default.removeItem(atPath: base + "/commands")
        try FileManager.default.createSymbolicLink(atPath: base + "/commands", withDestinationPath: "../private")

        let restarted = IPCManager(role: .daemon, baseDirectory: base)
        #expect(try restarted.loadPendingCommands().isEmpty)
        let attributes = try FileManager.default.attributesOfItem(atPath: folder.appending(path: "private").path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        #expect(try restarted.loadState()?.commitmentDelay == 604_800)
        try restarted.queueCommand(.cancelEmergencyUnlock)
        #expect(try restarted.loadPendingCommands().count == 1)
    }

    // MARK: Bad input

    @Test(arguments: [48, -5, Int.max, Int.min])
    func impossibleScheduleTimesAreClamped(hour: Int) throws {
        let json = #"{"id":"\#(UUID().uuidString)","startHour":\#(hour),"startMinute":\#(hour),"endHour":\#(hour),"endMinute":0,"weekdays":[0,2,9]}"#
        let window = try JSONDecoder().decode(ScheduleBasedTrigger.ScheduleWindow.self, from: Data(json.utf8))
        #expect((0...23).contains(window.startHour) && (0...59).contains(window.startMinute) && window.weekdays == [2])
        let list = BlocklistConfig(name: "A", domains: ["a.com"], triggers: [.scheduleBased(ScheduleBasedTrigger(windows: [window]))])
        var state = WillpowerState(blocklists: [list], commitmentDelay: 3_600)
        _ = DaemonCore.apply(.updateBlocklists([list]), to: &state, now: now)
        DaemonCore.tick(&state, now: now, calendar: TrustedClock.calendar(timeZone: "UTC"))
    }

    // MARK: Sync

    @Test func losingTheLocalListsDoesNotDeleteThemEverywhere() {
        let old = BlocklistConfig(name: "Games", domains: ["a.com"], createdAt: now, updatedAt: now)
        var edited = old
        edited.domains.append("b.com")
        edited.updatedAt = now + 60
        let other = BlocklistConfig(name: "News", domains: ["c.com"], createdAt: now, updatedAt: now)
        var ledger = SyncLedger()
        ledger.record(SyncSnapshot(lists: [edited, other], settings: SyncedSettings(commitmentDelay: 86_400)), now: now + 60)

        // An old backup came back: one list is missing and the other is an earlier version.
        ledger.record(SyncSnapshot(lists: [old], settings: SyncedSettings()), now: now + 600, isStart: true)
        #expect(ledger.snapshot().lists.sorted { $0.name < $1.name } == [edited, other])
        #expect(ledger.snapshot().settings?.commitmentDelay == 86_400)

        // An edit made while sync was not running still counts.
        edited.name = "Video Games"
        edited.updatedAt = now + 300
        ledger.record(SyncSnapshot(lists: [edited]), now: now + 600, isStart: true)
        #expect(ledger.snapshot().lists.map(\.name).sorted() == ["News", "Video Games"])
    }

    @Test func listsFromANewerVersionAreKept() {
        let list = BlocklistConfig(name: "Games", domains: ["a.com"], createdAt: now, updatedAt: now)
        let id = SyncItem.id(.list, list.id)
        var ledger = SyncLedger()
        ledger.merge(SyncItem(id: id, kind: .list, modifiedAt: now + 60, payload: Data(#"{"version":3}"#.utf8)))
        ledger.record(SyncSnapshot(), now: now + 600)
        ledger.record(SyncSnapshot(lists: [list]), now: now + 600)
        #expect(ledger.items[id]?.payload == Data(#"{"version":3}"#.utf8))
        #expect(ledger.snapshot().lists(replacing: [list]) == [list])
    }
}
