import Foundation
import Testing
@testable import WillpowerKit

struct SyncLedgerTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Two devices that exchange everything they have not sent.
    private struct Pair {
        var mac = SyncLedger()
        var phone = SyncLedger()

        mutating func exchange() {
            for _ in 0..<4 {
                for item in mac.unsent.compactMap({ mac.items[$0] }) { phone.merge(item); mac.markSent(item) }
                for item in phone.unsent.compactMap({ phone.items[$0] }) { mac.merge(item); phone.markSent(item) }
            }
        }
    }

    private func list(_ name: String, _ domains: [String], edited: TimeInterval = 0) -> BlocklistConfig {
        BlocklistConfig(name: name, domains: domains, createdAt: now, updatedAt: now.addingTimeInterval(edited))
    }

    private func block(_ list: BlocklistConfig, duration: TimeInterval, isLocked: Bool = true) -> ActiveBlock {
        ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now, expiresAt: now.addingTimeInterval(duration), isLocked: isLocked)
    }

    @Test func joiningKeepsBothDevicesLists() {
        var pair = Pair()
        let work = list("Work", ["a.com"]), games = list("Games", ["b.com"])
        pair.mac.record(SyncSnapshot(lists: [work]), now: now)
        pair.phone.record(SyncSnapshot(lists: [games]), now: now)
        pair.exchange()
        #expect(Set(pair.mac.snapshot().lists.map(\.name)) == ["Work", "Games"])
        #expect(pair.mac.snapshot() == pair.phone.snapshot())
        #expect(pair.mac.unsent.isEmpty && pair.phone.unsent.isEmpty)
    }

    @Test func aNewDeviceTakesTheSettingsOfTheOthers() {
        var pair = Pair()
        pair.mac.record(SyncSnapshot(settings: SyncedSettings(commitmentDelay: 86_400)), now: now)
        pair.phone.record(SyncSnapshot(settings: SyncedSettings()), now: now.addingTimeInterval(60))
        pair.exchange()
        #expect(pair.phone.snapshot().settings?.commitmentDelay == 86_400)
        pair.phone.record(SyncSnapshot(settings: SyncedSettings(commitmentDelay: 3_600)), now: now.addingTimeInterval(90))
        pair.exchange()
        #expect(pair.mac.snapshot().settings?.commitmentDelay == 3_600)
    }

    @Test(arguments: [0, 5, 6, 23], [false, true])
    func joiningKeepsTheStricterSettings(macResetHour: Int, macHasEmergencyUnlock: Bool) {
        let strict = SyncedSettings(commitmentDelay: 86_400)
        // Both were changed before sync was on, so neither edit is the newer one.
        let loose = SyncedSettings(dailyResetHour: macResetHour, dailyResetMinute: 30, emergencyUnlockEnabled: macHasEmergencyUnlock)
        var pair = Pair()
        pair.phone.record(SyncSnapshot(settings: strict), now: now)
        pair.mac.record(SyncSnapshot(settings: loose), now: now.addingTimeInterval(60))
        pair.exchange()
        var merged = strict
        (merged.dailyResetHour, merged.dailyResetMinute) = (macResetHour, 30)
        #expect(pair.mac.snapshot().settings == merged)
        #expect(pair.phone.snapshot().settings == merged)
        #expect(pair.mac.unsent.isEmpty && pair.phone.unsent.isEmpty)
    }

    @Test func joiningKeepsAResetTimeTheOthersNeverChose() {
        let mac = SyncedSettings(dailyResetHour: 6, dailyResetMinute: 30)
        for (phoneHour, expected) in [(5, [6, 30]), (4, [4, 0])] {
            var pair = Pair()
            pair.phone.record(SyncSnapshot(settings: SyncedSettings(dailyResetHour: phoneHour)), now: now)
            pair.phone.record(SyncSnapshot(settings: SyncedSettings(dailyResetHour: phoneHour, commitmentDelay: 86_400)), now: now + 60)
            pair.mac.record(SyncSnapshot(settings: mac), now: now + 120)
            pair.exchange()
            for settings in [pair.mac.snapshot().settings, pair.phone.snapshot().settings] {
                #expect(settings.map { [$0.dailyResetHour, $0.dailyResetMinute] } == expected)
                #expect(settings?.commitmentDelay == 86_400)
            }
            // Later edits win as always, also one back to the default.
            pair.phone.record(SyncSnapshot(settings: SyncedSettings(commitmentDelay: 86_400)), now: now + 180)
            pair.exchange()
            #expect(pair.mac.snapshot().settings == SyncedSettings(commitmentDelay: 86_400))
            #expect(pair.mac.unsent.isEmpty && pair.phone.unsent.isEmpty)
        }
    }

    @Test func turningOnAllowlistsReachesTheOtherDevice() throws {
        var pair = Pair()
        var phone = WillpowerState()
        #expect(!phone.allowlistsEnabled && !SyncedSettings().allowlistsEnabled)
        pair.mac.record(SyncSnapshot(settings: SyncedSettings()), now: now)
        pair.exchange()
        #expect(DaemonCore.apply(.setAllowlistsEnabled(isEnabled: true), to: &phone, now: now))
        pair.phone.record(SyncSnapshot(settings: Commitment.requestedSettings(in: phone)), now: now + 60)
        pair.exchange()
        #expect(pair.mac.snapshot().settings?.allowlistsEnabled == true)
        // Settings synced by an early 2.0 build, and state from 1.x, do not have the key.
        let early = Data(#"{"dailyResetHour":5,"dailyResetMinute":0,"commitmentDelay":3600,"emergencyUnlockEnabled":true}"#.utf8)
        #expect(try JSONDecoder().decode(SyncedSettings.self, from: early) == SyncedSettings(commitmentDelay: 3_600, emergencyUnlockEnabled: true, emergencyUnlockWait: nil))
    }

    /// Settings as 2.0.0 writes them, without a wait for the emergency unlock.
    private func olderSettings(resetHour: Int = 5) -> SyncedSettings {
        SyncedSettings(dailyResetHour: resetHour, emergencyUnlockEnabled: true, emergencyUnlockWait: nil)
    }

    @Test func theEmergencyWaitReachesTheOtherDeviceThroughCommitment() {
        var pair = Pair()
        var mac = WillpowerState(commitmentDelay: 86_400)
        pair.phone.record(SyncSnapshot(settings: SyncedSettings(commitmentDelay: 86_400)), now: now)
        pair.phone.record(SyncSnapshot(settings: SyncedSettings(commitmentDelay: 86_400, emergencyUnlockWait: 0)), now: now + 60)
        pair.exchange()
        for command in pair.mac.snapshot().commands(for: mac, ended: [], now: now) { _ = DaemonCore.apply(command, to: &mac, now: now) }
        #expect(mac.emergencyUnlockWait == 1_800 && mac.pendingChanges.map(\.target) == [.emergencyUnlockWait(seconds: 0)])
        // The Mac now asks for the same settings, so it has nothing to send back.
        #expect(pair.mac.snapshot().commands(for: mac, ended: [], now: now).isEmpty)
        pair.mac.record(SyncSnapshot(settings: Commitment.requestedSettings(in: mac)), now: now + 120)
        #expect(pair.mac.unsent.isEmpty)
    }

    @Test func anEditFromAnOlderVersionKeepsTheWait() throws {
        var pair = Pair()
        var mac = WillpowerState()
        mac.emergencyUnlockEnabled = true
        mac.emergencyUnlockWait = 3_600
        pair.mac.record(SyncSnapshot(settings: Commitment.requestedSettings(in: mac)), now: now)
        pair.exchange()
        pair.phone.record(SyncSnapshot(settings: olderSettings(resetHour: 7)), now: now + 60)
        pair.exchange()
        for command in pair.mac.snapshot().commands(for: mac, ended: [], now: now + 60) { _ = DaemonCore.apply(command, to: &mac, now: now + 60) }
        #expect(mac.dailyResetHour == 7 && mac.emergencyUnlockWait == 3_600)
        // The next change here shares the wait again.
        pair.mac.record(SyncSnapshot(settings: Commitment.requestedSettings(in: mac)), now: now + 120)
        pair.exchange()
        #expect(pair.phone.snapshot().settings == SyncedSettings(dailyResetHour: 7, emergencyUnlockEnabled: true, emergencyUnlockWait: 3_600))
    }

    @Test func updatingWillpowerIsNoEditOfTheSettings() {
        var ledger = SyncLedger()
        ledger.record(SyncSnapshot(settings: olderSettings()), now: now)
        let before = ledger.items
        // The first launch after the update knows the default wait. Newer settings from another device must still win.
        ledger.record(SyncSnapshot(settings: SyncedSettings(emergencyUnlockEnabled: true)), now: now + 60)
        #expect(ledger.items == before)
    }

    @Test func newestEditWinsOnBothDevices() {
        var pair = Pair()
        var work = list("Work", ["a.com"])
        pair.mac.record(SyncSnapshot(lists: [work]), now: now)
        pair.exchange()

        work.domains = ["mac.com"]
        work.updatedAt = now.addingTimeInterval(10)
        pair.mac.record(SyncSnapshot(lists: [work]), now: now.addingTimeInterval(10))
        work.domains = ["phone.com"]
        work.updatedAt = now.addingTimeInterval(20)
        pair.phone.record(SyncSnapshot(lists: [work]), now: now.addingTimeInterval(20))
        pair.exchange()
        #expect(pair.mac.snapshot().lists.map(\.domains) == [["phone.com"]])
        #expect(pair.mac.items == pair.phone.items)
    }

    @Test func deletingAListReachesTheOtherDevice() {
        var pair = Pair()
        let work = list("Work", ["a.com"])
        pair.mac.record(SyncSnapshot(lists: [work]), now: now)
        pair.exchange()
        pair.phone.record(SyncSnapshot(), now: now.addingTimeInterval(5))
        pair.exchange()
        #expect(pair.mac.snapshot().lists.isEmpty)
        #expect(pair.mac.items == pair.phone.items)
    }

    @Test func undoingADeletionBeatsTheCopyInICloud() {
        var ledger = SyncLedger()
        var work = list("Work", ["a.com"])
        ledger.record(SyncSnapshot(lists: [work]), now: now)
        ledger.record(SyncSnapshot(), now: now + 5)
        let deletion = ledger.items[SyncItem.id(.list, work.id)]!
        ledger.markSent(deletion)
        // iCloud sends the deletion back just after the user undid it.
        work.updatedAt = now + 6
        ledger.record(SyncSnapshot(lists: [work]), now: now + 6)
        ledger.merge(deletion)
        #expect(ledger.snapshot().lists == [work])
        #expect(ledger.unsent == [deletion.id])
    }

    @Test func recordingTheSameValuesSendsNothing() {
        var ledger = SyncLedger()
        let window = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 17, endMinute: 0, weekdays: [1, 2, 3, 4, 5, 6, 7])
        var work = list("Work", ["a.com"])
        work.triggers = [.scheduleBased(ScheduleBasedTrigger(windows: [window]))]
        let snapshot = SyncSnapshot(lists: [work], settings: SyncedSettings())
        ledger.record(snapshot, now: now)
        for item in ledger.items.values { ledger.markSent(item) }
        work.isActive = true
        ledger.record(SyncSnapshot(lists: [work], settings: SyncedSettings()), now: now.addingTimeInterval(60))
        #expect(ledger.unsent.isEmpty)
    }

    @Test func blocksMergeTowardTheStricterVersion() throws {
        var pair = Pair()
        let work = list("Work", ["a.com"])
        var shared = block(work, duration: 600, isLocked: false)
        pair.mac.record(SyncSnapshot(lists: [work], blocks: [shared]), now: now)
        pair.exchange()

        shared.expiresAt = now.addingTimeInterval(7_200)
        pair.mac.record(SyncSnapshot(lists: [work], blocks: [shared]), now: now.addingTimeInterval(1))
        shared.expiresAt = now.addingTimeInterval(900)
        shared.isLocked = true
        pair.phone.record(SyncSnapshot(lists: [work], blocks: [shared]), now: now.addingTimeInterval(2))
        pair.exchange()
        for ledger in [pair.mac, pair.phone] {
            let merged = try #require(ledger.snapshot().blocks.first)
            #expect(merged.isLocked && merged.expiresAt == now.addingTimeInterval(7_200))
        }
        #expect(pair.mac.unsent.isEmpty && pair.phone.unsent.isEmpty)
    }

    @Test(arguments: [false, true]) func anExtensionCountsOnADeviceWhereTheBlockAlreadyRanOut(isLocked: Bool) {
        var pair = Pair()
        let work = list("Work", ["a.com"])
        var shared = block(work, duration: 600, isLocked: isLocked)
        pair.mac.record(SyncSnapshot(lists: [work], blocks: [shared]), now: now)
        pair.exchange()

        shared.expiresAt = now + 3_600
        pair.phone.record(SyncSnapshot(lists: [work], blocks: [shared]), now: now + 500)
        pair.mac.record(SyncSnapshot(lists: [work]), now: now + 601)
        pair.exchange()

        for ledger in [pair.mac, pair.phone] {
            #expect(ledger.snapshot().blocks == [shared])
            #expect(ledger.endedBlocks.isEmpty)
        }
        var mac = WillpowerState(blocklists: [work])
        for command in pair.mac.snapshot().blockCommands(for: mac, ended: pair.mac.endedBlocks, now: now + 602) {
            _ = DaemonCore.apply(command, to: &mac, now: now + 602)
        }
        #expect(mac.activeBlocks == [shared])
    }

    /// With Commitment on, a deleted list stays in force until the wait ends, so its block still counts until then.
    @Test(arguments: [false, true], [0, 1_800])
    func onlyALockedBlockOutlivesItsDeletedList(isLocked: Bool, commitmentDelay: Int) {
        var pair = Pair()
        let work = list("Work", ["a.com"])
        let shared = block(work, duration: 3_600, isLocked: isLocked)
        pair.mac.record(SyncSnapshot(lists: [work], blocks: [shared]), now: now)
        pair.exchange()
        pair.mac.record(SyncSnapshot(), now: now + 10)
        pair.exchange()

        // This device missed the start of the block, and hears of it together with the deletion.
        let remote = pair.phone.snapshot()
        var phone = WillpowerState(blocklists: [work], commitmentDelay: commitmentDelay)
        func sync(at time: Date) {
            for command in remote.commands(for: phone, ended: pair.phone.endedBlocks, now: time) {
                _ = DaemonCore.apply(command, to: &phone, now: time)
            }
        }
        sync(at: now + 20)
        #expect(phone.activeBlocks == (isLocked || commitmentDelay > 0 ? [shared] : []))

        let afterWait = now + 20 + TimeInterval(commitmentDelay)
        DaemonCore.tick(&phone, now: afterWait, calendar: TrustedClock.calendar(timeZone: "UTC"))
        sync(at: afterWait + 1)
        #expect(phone.blocklists.isEmpty)
        #expect(phone.activeBlocks == (isLocked ? [shared] : []))
    }

    @Test func aDeletionWaitsWhenCommitmentArrivesWithIt() {
        let work = list("Work", ["a.com"])
        let limit = IndependentTrigger(name: "Limit", urlPatterns: [URLPattern(pattern: "x.com/", associatedDomain: "x.com")],
                                       maxVisits: 1, blockDurationSeconds: 900)
        var phone = WillpowerState(blocklists: [work], independentTriggers: [limit])
        let remote = SyncSnapshot(settings: SyncedSettings(commitmentDelay: 86_400))
        for command in remote.commands(for: phone, ended: [], now: now) { _ = DaemonCore.apply(command, to: &phone, now: now) }
        #expect(phone.blocklists == [work] && phone.independentTriggers == [limit])
        #expect(phone.pendingChanges.map(\.appliesAt) == [now + 86_400, now + 86_400])
    }

    @Test func aBlockThatRanOutIsForgottenAfterAMonth() {
        var ledger = SyncLedger()
        let work = list("Work", ["a.com"])
        let old = block(work, duration: 600)
        ledger.record(SyncSnapshot(lists: [work], blocks: [old]), now: now)
        ledger.record(SyncSnapshot(lists: [work]), now: now + 600 + 29 * 86_400)
        #expect(ledger.snapshot().blocks == [old])
        ledger.record(SyncSnapshot(lists: [work]), now: now + 600 + 30 * 86_400)
        #expect(ledger.snapshot().blocks.isEmpty)
    }

    @Test func aStoppedBlockEndsOnTheOtherDeviceUnlessItIsLockedThere() {
        var pair = Pair()
        let work = list("Work", ["a.com"])
        let shared = block(work, duration: 600, isLocked: false)
        pair.mac.record(SyncSnapshot(lists: [work], blocks: [shared]), now: now)
        pair.exchange()
        pair.mac.recordEnded([shared.id], now: now.addingTimeInterval(5))
        pair.exchange()
        #expect(pair.phone.endedBlocks == [shared.id])

        for isLocked in [false, true] {
            var local = shared
            local.isLocked = isLocked
            let state = WillpowerState(blocklists: [work], activeBlocks: [local])
            let commands = pair.phone.snapshot().blockCommands(for: state, ended: pair.phone.endedBlocks, now: now.addingTimeInterval(6))
            #expect(commands.count == (isLocked ? 0 : 1))
        }

        // The phone still runs its copy for a moment. That must not revive the block on the Mac.
        pair.phone.record(SyncSnapshot(lists: [work], blocks: [shared]), now: now.addingTimeInterval(6))
        pair.exchange()
        #expect(pair.mac.snapshot().blocks.isEmpty)
    }

    @Test func aDeviceJoinsBlocksItDoesNotCoverYet() {
        let work = list("Work", ["a.com"])
        let remote = block(work, duration: 3_600)
        let snapshot = SyncSnapshot(lists: [work], blocks: [remote])
        var state = WillpowerState(blocklists: [work])
        #expect(snapshot.blockCommands(for: state, ended: [], now: now).count == 1)
        state.activeBlocks = [block(work, duration: 7_200)]
        #expect(snapshot.blockCommands(for: state, ended: [], now: now).isEmpty)
        state.activeBlocks = []
        state.releases = [BlockRelease(blockId: remote.id, listId: work.id, releasedAt: now, until: now.addingTimeInterval(3_600))]
        #expect(snapshot.blockCommands(for: state, ended: [], now: now).isEmpty)
    }

    @Test func onlyBlocksMeantForEveryDeviceAreShared() {
        let work = list("Work", ["a.com"])
        var local = block(work, duration: 60)
        local.isLocalOnly = true
        let scheduled = ActiveBlock(list: work, reason: .scheduleBasedTrigger, startedAt: now, expiresAt: now.addingTimeInterval(60), isLocked: true)
        let everywhere = block(work, duration: 60)
        #expect(SyncSnapshot.shareable([local, scheduled, everywhere]) == [everywhere])
    }

    @Test func anUnlockReachesTheOtherDevicesAndIsForgottenAfterAWeek() {
        var pair = Pair()
        let work = list("Work", ["a.com"])
        let shared = block(work, duration: 3 * 86_400)
        pair.mac.record(SyncSnapshot(lists: [work], blocks: [shared]), now: now)
        pair.exchange()
        let unlock = BlockRelease(blockId: shared.id, listId: work.id, releasedAt: now + 60, until: now + 86_460)
        pair.mac.record(SyncSnapshot(lists: [work], unlocks: [unlock]), now: now + 60)
        pair.exchange()
        #expect(pair.phone.snapshot().unlocks == [unlock])
        #expect(pair.phone.snapshot().blocks.isEmpty)
        // The Mac drops its own note once the schedule may run again. The phone may still have to hear of it.
        pair.mac.record(SyncSnapshot(lists: [work]), now: now + 2 * 86_400)
        #expect(pair.mac.snapshot().unlocks == [unlock])
        pair.mac.record(SyncSnapshot(lists: [work]), now: now + 8 * 86_400)
        pair.exchange()
        #expect(pair.phone.snapshot().unlocks.isEmpty)
    }

    @Test func aPhoneWithoutAccessIsReportedAtOnceAndThenDaily() {
        var alerts = ProtectionAlerts()
        var phone = SyncedDevice(id: UUID(), name: "Phone", kind: .phone, lastSeen: now, isProtected: false)
        let mac = SyncedDevice(id: UUID(), name: "Mac", kind: .mac, lastSeen: now, isProtected: false)
        #expect(alerts.due(for: [phone, mac], now: now) == [phone])
        #expect(alerts.due(for: [phone, mac], now: now + 86_399).isEmpty)
        #expect(alerts.due(for: [phone, mac], now: now + 86_400) == [phone])
        phone.isProtected = true
        #expect(alerts.due(for: [phone], now: now + 86_500).isEmpty)
        phone.isProtected = false
        #expect(alerts.due(for: [phone], now: now + 86_600) == [phone])
    }

    @Test func aDeviceIsForgottenAfterAMonthOfSilence() {
        let mac = SyncedDevice(id: UUID(), name: "Mac", kind: .mac, lastSeen: now, isProtected: true)
        let phone = SyncedDevice(id: UUID(), name: "Phone", kind: .phone, lastSeen: now, isProtected: false)
        #expect([mac, phone].others(than: mac.id, now: now) == [phone])
        #expect([mac, phone].others(than: mac.id, now: now + 29 * 86_400) == [phone])
        #expect([mac, phone].others(than: mac.id, now: now + 30 * 86_400).isEmpty)
    }
}
