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
    /// How iOS 26.4 matches a filter entry: it drops `www.`, covers subdomains, and compares paths from the start.
    private func isCovered(_ url: String, by entries: [String]) -> Bool {
        func parts(_ text: String) -> (host: String, path: String) {
            let text = text.hasPrefix("www.") ? String(text.dropFirst(4)) : text
            let slash = text.firstIndex(of: "/") ?? text.endIndex
            return (String(text[..<slash]), String(text[slash...]))
        }
        let page = parts(url)
        return entries.map(parts).contains { SiteCatalog.matches(page.host, site: $0.host) && page.path.hasPrefix($0.path) }
    }

    /// Videos play from the desktop home page, so it has to be closed too.
    @Test(arguments: [["youtube.com"], ["youtu.be"], ["youtube.com", "accounts.youtube.com", "x.com"]])
    func noYouTubePageOpens(blocked: Set<String>) {
        let entries = SiteCatalog.screenTimeDomains(blocking: blocked).domains
        for url in ["www.youtube.com/", "www.youtube.com/?app=desktop", "m.youtube.com/", "music.youtube.com/", "www.youtube.com/watch?v=1",
                    "youtu.be/1", "www.youtube-nocookie.com/embed/1", "www.youtubeeducation.com/embed/1", "youtube.googleapis.com/embed/1", "www.youtubekids.com/watch?v=1"] {
            #expect(isCovered(url, by: entries), "\(url)")
        }
        for url in ["accounts.google.com/", "docs.google.com/", "www.googleapis.com/"] {
            #expect(!isCovered(url, by: entries), "\(url)")
        }
    }

    @Test func theCountOfOpenSitesFollowsTheWebFilter() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let allow = BlocklistConfig(name: "Allow", domains: ["google.com", "github.com"], mode: .allow)
        let blocks = [allow, BlocklistConfig(name: "Block", domains: ["scholar.google.com"])].map {
            ActiveBlock(list: $0, reason: .manualActivation, startedAt: now, expiresAt: now + 60, isLocked: false)
        }
        #expect(DaemonCore.openSites(of: blocks[0], running: blocks, now: now) == ["google.com", "github.com"])
        #expect(DaemonCore.openSites(of: blocks[0], running: blocks, now: now, inScreenTime: true) == ["github.com"])
        #expect(DaemonCore.closedSiteCount(starting: allow, running: [blocks[1]], now: now, inScreenTime: true) == 1)
    }

    @Test func anAllowlistNeverOpensABlockedSite() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func openEntries(allowing allowed: [String], blocking blocked: [String]) -> [String] {
            let lists = [BlocklistConfig(name: "Allow", domains: allowed, mode: .allow), BlocklistConfig(name: "Block", domains: blocked)]
            let blocks = lists.map { ActiveBlock(list: $0, reason: .manualActivation, startedAt: now, expiresAt: now + 60, isLocked: false) }
            let targets = DaemonCore.enforcementTargets(for: WillpowerState(activeBlocks: blocks), now: now)
            return SiteCatalog.screenTimeDomains(allowing: targets.allowedDomains, blocking: targets.blockedDomains)
        }
        let allowed = ["google.com", "www.reddit.com", "youtube.com", "x.com", "github.com"]
        for blocked in ["scholar.google.com", "www.google.com", "old.reddit.com", "music.youtube.com", "youtu.be", "mobile.twitter.com", "x.com"] {
            let entries = openEntries(allowing: allowed, blocking: [blocked])
            #expect(!isCovered(blocked + "/", by: entries), "\(blocked)")
            #expect(isCovered("github.com/", by: entries), "\(blocked)")
        }
        #expect(openEntries(allowing: allowed, blocking: ["scholar.google.com"]) == ["github.com", "reddit.com", "x.com", "youtube.com"])
    }

    @Test func listedAndPickedSitesComeBeforeSisterSites() {
        let listed = Set((0..<45).map { "site\($0).com" } + ["youtube.com", "x.com"])
        let result = SiteCatalog.screenTimeDomains(blocking: listed, leavingRoomFor: 1)
        #expect(result.domains.count == SiteCatalog.screenTimeLimit - 1)
        #expect(result.skipped == 0)
        #expect(listed.isSubset(of: result.domains))
        #expect(Set(SiteCatalog.screenTimeDomains(blocking: listed, leavingRoomFor: 9).domains) == listed)
    }

    @Test func listsStayInsideTheLimit() {
        let result = SiteCatalog.screenTimeDomains(blocking: Set((0..<60).map { "site\($0).com" }))
        #expect(result.domains.count == SiteCatalog.screenTimeLimit)
        #expect(result.skipped == 10)
    }

    @Test func addingWebsitesNeverPushesOutOnesTheFilterHolds() {
        let added = Set((0..<50).map { "a\($0).com" })
        let held = SiteCatalog.screenTimeDomains(blocking: ["twitter.com", "z.com"]).domains
        #expect(Set(held) == ["twitter.com", "x.com", "z.com"])

        let result = SiteCatalog.screenTimeDomains(blocking: added.union(["twitter.com", "z.com"]), keeping: held)
        #expect(result.domains.count == SiteCatalog.screenTimeLimit)
        #expect(result.domains.starts(with: held))
        #expect(result.skipped == 3)
        #expect(SiteCatalog.screenTimeDomains(blocking: added, keeping: result.domains).domains.count == added.count)
    }
}

/// Stands in for Screen Time tokens.
private struct Apps: DeviceAppSelection {
    var names: Set<String> = []
    init() {}
    init(_ names: String...) { self.names = Set(names) }
    var isEmpty: Bool { names.isEmpty }
    func union(_ other: Apps) -> Apps { var copy = self; copy.names.formUnion(other.names); return copy }
    func subtracting(_ other: Apps) -> Apps { var copy = self; copy.names.subtract(other.names); return copy }
    func covers(_ other: Apps) -> Bool { names.isSuperset(of: other.names) }
}

struct AppGuideTests {
    @Test func eachTickGoesToTheAppTheGuideAskedFor() {
        var guide = AppGuide<Apps>(steps: ["x.com", "youtube.com", "instagram.com"])
        #expect(guide.current == "x.com")
        guide.pick(Apps("X"))
        #expect(guide.current == "youtube.com")
        guide.skip()
        #expect(guide.current == "instagram.com")
        guide.pick(Apps("X", "Instagram"))
        #expect(guide.current == nil)
        #expect(guide.changes == ["x.com": Apps("X"), "instagram.com": Apps("Instagram")])
    }

    @Test func untickingGoesBackToThatApp() {
        var guide = AppGuide<Apps>(steps: ["x.com", "youtube.com"])
        guide.pick(Apps("Xcode"))
        guide.pick(Apps())
        #expect(guide.current == "x.com")
        guide.pick(Apps("X"))
        #expect(guide.current == "youtube.com")
        #expect(guide.changes == ["x.com": Apps("X")])
    }

    @Test func aTickNobodyAskedForIsDropped() {
        var guide = AppGuide<Apps>(steps: ["x.com"])
        guide.pick(Apps("X"))
        guide.pick(Apps("X", "Chess"))
        #expect(guide.pickerNumber == 1)
        guide.pick(Apps())
        #expect(guide.changes == ["x.com": Apps("X")], "the new picker is empty, which unticks nothing")
        #expect(guide.current == nil)
    }

    @Test func untickingWorksAfterTheLastStep() {
        var guide = AppGuide<Apps>(steps: ["x.com"])
        guide.pick(Apps("X"))
        guide.pick(Apps())
        #expect(guide.current == "x.com")
        #expect(guide.changes.isEmpty)
    }

    /// The picker may hand back other tokens for apps it was opened with, so it opens empty.
    @Test func earlierAppsAreNotTickedAndSurvive() {
        var guide = AppGuide(steps: ["x.com", "youtube.com"], choices: ["x.com": Apps("X")])
        guide.pick(Apps())
        #expect(guide.current == "youtube.com")
        guide.pick(Apps("YouTube"))
        #expect(guide.choice(for: "x.com") == Apps("X"))
        #expect(guide.changes == ["youtube.com": Apps("YouTube")])
    }

    @Test func anOpenedStepTakesMoreAppsOrLosesThem() {
        var guide = AppGuide(steps: ["youtube.com"], choices: ["youtube.com": Apps("YouTube")])
        guide.open("youtube.com")
        guide.pick(Apps("Music"))
        #expect(guide.changes == ["youtube.com": Apps("YouTube", "Music")])
        #expect(guide.current == "youtube.com")
        guide.clear()
        #expect(guide.current == "youtube.com")
        #expect(guide.changes == ["youtube.com": Apps()])
    }

    /// The picker keeps its ticks when the app sets another selection, so a removed app needs a new picker.
    @Test func aRemovedAppIsNotCountedAgainWithTheNextOne() {
        var guide = AppGuide<Apps>(steps: ["instagram.com", "youtube.com"])
        guide.pick(Apps("Wrong"))
        guide.pick(Apps("Wrong", "YouTube"))
        guide.open("instagram.com")
        guide.clear()
        #expect(guide.pickerNumber == 1)
        guide.pick(Apps())
        guide.pick(Apps("Instagram"))
        #expect(guide.changes == ["instagram.com": Apps("Instagram"), "youtube.com": Apps("YouTube")])
        #expect(guide.current == nil)
    }

    @Test func aSkippedAppCanStillBePicked() {
        var guide = AppGuide<Apps>(steps: ["x.com", "youtube.com"])
        guide.skip()
        guide.skip()
        #expect(guide.current == nil)
        guide.open("x.com")
        guide.pick(Apps("X"))
        #expect(guide.current == nil, "a skipped app is not asked for again")
        #expect(guide.changes == ["x.com": Apps("X")])
    }
}

struct DeviceAppRulesTests {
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

    /// What a visit trigger on a Mac starts. It belongs to no list.
    private func triggerBlock(_ domains: String..., mode: BlocklistMode = .block) -> ActiveBlock {
        ActiveBlock(blocklistId: UUID(), domains: domains, mode: mode, startedAt: now, expiresAt: now + 100, reason: .visitCountTrigger)
    }

    @Test(arguments: [("x.com", true), ("twitter.com", true), ("www.x.com", true), ("mobile.twitter.com", false), ("example.com", false)])
    func aBlockedWebsiteBringsItsApp(domain: String, isCovered: Bool) {
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("X"), forSite: SiteCatalog.app(for: "twitter.com").site, commitmentDelay: 0, now: now)
        rules.update(for: WillpowerState(activeBlocks: [triggerBlock(domain)]), now: now)
        #expect(rules.enforced == (isCovered ? Apps("X") : Apps()))
        #expect(rules.desiredApps(blockedWith: [domain]) == (isCovered ? Apps("X") : Apps()))
    }

    @Test func aVisitTriggerOnAMacBlocksTheAppOnThePhone() throws {
        let pattern = URLPattern(pattern: "x.com/", associatedDomain: "x.com")
        let trigger = IndependentTrigger(name: "Limit X", urlPatterns: [pattern], maxVisits: 1, blockDurationSeconds: 900)
        var mac = WillpowerState(independentTriggers: [trigger])
        _ = DaemonCore.apply(.reportVisit(patternId: pattern.id, url: "https://x.com/a/status/1"), to: &mac, now: now)
        DaemonCore.tick(&mac, now: now, calendar: TrustedClock.calendar(timeZone: "UTC"))

        var phone = WillpowerState(independentTriggers: [trigger])
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("X"), forSite: "x.com", commitmentDelay: 0, now: now)
        let shared = SyncSnapshot(lists: [], triggers: [trigger], blocks: SyncSnapshot.shareable(mac.activeBlocks), settings: nil, devices: [])
        for command in shared.blockCommands(for: phone, ended: [], now: now) { _ = DaemonCore.apply(command, to: &phone, now: now) }
        rules.update(for: phone, now: now)
        #expect(rules.enforced == Apps("X"))
        #expect(phone.name(of: try #require(phone.activeBlocks.first)) == "Limit X")
        rules.update(for: phone, now: now + 900)
        #expect(rules.enforced.isEmpty)
    }

    @Test func blockingAWebsiteCoversTheAppsOfItsSubdomains() {
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("Music"), forSite: "music.youtube.com", commitmentDelay: 0, now: now)
        #expect(rules.desiredApps(blockedWith: ["youtu.be"]) == Apps("Music"))
        #expect(rules.desiredApps(blockedWith: ["studio.youtube.com"]).isEmpty)
    }

    @Test func anAllowlistLeavesAppsOpen() {
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("X"), forSite: "x.com", commitmentDelay: 0, now: now)
        rules.update(for: WillpowerState(activeBlocks: [triggerBlock("x.com", mode: .allow)]), now: now)
        #expect(rules.enforced.isEmpty)
    }

    @Test func aRunningBlockGainsAnAppOfItsWebsiteAndKeepsIt() {
        var rules = DeviceAppRules<Apps>()
        let running = WillpowerState(activeBlocks: [triggerBlock("x.com")])
        rules.update(for: running, now: now)
        #expect(rules.enforced.isEmpty)
        rules.set(Apps("X"), forSite: "x.com", commitmentDelay: 0, now: now + 1)
        rules.update(for: running, now: now + 1)
        #expect(rules.enforced == Apps("X"))
        rules.set(Apps(), forSite: "x.com", commitmentDelay: 0, now: now + 2)
        rules.update(for: running, now: now + 2)
        #expect(rules.sites.isEmpty)
        #expect(rules.enforced == Apps("X"))
        rules.update(for: running, now: now + 100)
        #expect(rules.enforced.isEmpty)
    }

    @Test func removingTheAppOfAWebsiteWaits() {
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("X"), forSite: "x.com", commitmentDelay: 60, now: now)
        #expect(rules.waitingTimes.isEmpty, "adding one does not wait")
        rules.set(Apps(), forSite: "x.com", commitmentDelay: 60, now: now)
        #expect(rules.waitingTimes == [now + 60])
        #expect(rules.desired(forSite: "x.com").isEmpty)
        #expect(rules.desiredApps(blockedWith: ["x.com"]).isEmpty)
        rules.apply(ClockCorrection(since: now - 1, until: now + 1, seconds: 30))
        rules.update(for: WillpowerState(activeBlocks: [triggerBlock("x.com")]), now: now + 60)
        #expect(rules.enforced == Apps("X"), "a clock correction keeps the full wait")
        rules.undo(site: "x.com")
        rules.update(for: WillpowerState(), now: now + 1_000)
        #expect(rules.sites == ["x.com": Apps("X")])
    }

    @Test func filesFromBeforeSiteAppsStillOpen() throws {
        var rules = DeviceAppRules<Apps>()
        rules.set(Apps("Chess"), for: list.id, commitmentDelay: 0, now: now)
        rules.update(for: state(blockEnds: now + 100), now: now)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(rules)) as? [String: Any])
        json["sites"] = nil
        json["pendingSites"] = nil
        let old = try JSONDecoder().decode(DeviceAppRules<Apps>.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old == rules)
    }

    /// iOS answers "not installed" for every scheme the app does not declare.
    @Test func theAppDeclaresEveryScheme() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: root.appending(path: "WillpowerMobile/Info.plist")), format: nil)
        let declared = try #require((plist as? [String: Any])?["LSApplicationQueriesSchemes"] as? [String])
        #expect(declared.sorted() == SiteCatalog.detectableApps.compactMap(\.scheme).sorted())
        #expect(declared.count <= 25, "the limit for builds with the iOS 27 SDK")
    }

    @Test func siteAppsComeFromListsTriggersAndBlocks() {
        let picked = BlocklistConfig(name: "Picked", domains: ["reddit.com"])
        var state = WillpowerState(
            blocklists: [BlocklistConfig(name: "Social", domains: ["zeta.example", "twitter.com", "x.com"]), picked,
                         BlocklistConfig(name: "Allow", domains: ["netflix.com"], mode: .allow)],
            independentTriggers: [
                IndependentTrigger(name: "On", urlPatterns: [URLPattern(pattern: "youtube.com/shorts", associatedDomain: "youtube.com")], maxVisits: 1, blockDurationSeconds: 60),
                IndependentTrigger(name: "Off", urlPatterns: [URLPattern(pattern: "hulu.com", associatedDomain: "hulu.com")], maxVisits: 1, blockDurationSeconds: 60, isEnabled: false)
            ],
            activeBlocks: [triggerBlock("tiktok.com")]
        )
        state.listsWithDeviceApps = [picked.id]
        #expect(DaemonCore.siteApps(in: state).map(\.name) == ["Reddit", "TikTok", "X", "YouTube", "zeta.example"])
        #expect(DaemonCore.siteApps(in: state, withoutOwnApps: true).map(\.name) == ["TikTok", "X", "YouTube", "zeta.example"])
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
