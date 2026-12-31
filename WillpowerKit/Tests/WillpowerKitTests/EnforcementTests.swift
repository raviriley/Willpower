import Foundation
import Testing
@testable import WillpowerKit

struct EnforcementTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func block(_ list: BlocklistConfig, startedAgo: TimeInterval = 120, duration: TimeInterval = 3_600, isLocked: Bool = true) -> ActiveBlock {
        ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now.addingTimeInterval(-startedAgo), expiresAt: now.addingTimeInterval(duration), isLocked: isLocked)
    }

    // MARK: Google

    @Test func blockingYouTubeKeepsGoogleSignInWorking() {
        let targets = EnforcementTargets(blockedDomains: ["youtube.com"])
        #expect(targets.hostNames.isSuperset(of: ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be", "www.youtube-nocookie.com",
                                                        "www.youtubeeducation.com", "www.youtubekids.com", "youtube.googleapis.com"]))
        #expect(!targets.hostNames.contains("accounts.youtube.com"))
        #expect(!targets.hostNames.contains { $0.hasSuffix("google.com") })
        let rules = TabRules(targets: targets)
        #expect(rules.reason(toBlock: "https://accounts.youtube.com/accounts/SetSID") == nil)
        #expect(rules.reason(toBlock: "https://kids.youtube.com/") == .site("youtube.com"))
    }

    @Test(arguments: [("youtube.com", true), ("docs.google.com", true), ("google.co.uk", true), ("google.de", true),
                      ("notgoogle.com", false), ("google.example.com", false), ("reddit.com", false)])
    func recognizesGoogleSites(domain: String, isGoogle: Bool) {
        #expect(SiteCatalog.isServedByGoogle(domain) == isGoogle)
    }

    @Test func allowingAGoogleSiteDoesNotAllowYouTube() {
        let docs = EnforcementTargets(allowedDomains: ["docs.google.com"], isAllowListActive: true)
        #expect(docs.hostNames.contains("www.youtube.com"))
        let both = EnforcementTargets(allowedDomains: ["docs.google.com", "youtube.com"], isAllowListActive: true)
        #expect(!both.hostNames.contains("www.youtube.com"))
        #expect(!EnforcementTargets(allowedDomains: ["github.com"], isAllowListActive: true).hostNames.contains("www.youtube.com"))
    }

    // MARK: Private Relay

    @Test(arguments: [EnforcementTargets(blockedDomains: ["a.com"]), EnforcementTargets(blocksAdultContent: true),
                      EnforcementTargets(allowedDomains: ["a.com"], isAllowListActive: true)])
    func anyWebsiteBlockTurnsOffPrivateRelayByName(targets: EnforcementTargets) {
        #expect(targets.hostNames.isSuperset(of: ["mask.icloud.com", "mask-h2.icloud.com"]))
        // It answers from the same addresses as iCloud Drive, CloudKit, and sign-in.
        #expect(!targets.hostNames.contains("mask-api.icloud.com"))
    }

    @Test func blocksWithoutWebsitesLeavePrivateRelayOn() {
        #expect(EnforcementTargets(keywords: ["news"], blockedApps: ["com.game"]).hostNames.isEmpty)
        #expect(EnforcementTargets().hostNames.isEmpty)
    }

    // MARK: Tabs

    @Test func tabsMatchSubdomainsKeywordsAndAdultSites() {
        let targets = EnforcementTargets(blockedDomains: ["reddit.com", "twitter.com"], blocksAdultContent: true, keywords: ["world cup", "ab"])
        let rules = TabRules(targets: targets, adultDomains: ["adult.example"])
        #expect(rules.reason(toBlock: "https://fr.reddit.com/r/all") == .site("reddit.com"))
        #expect(rules.reason(toBlock: "https://reddit.com./") == .site("reddit.com"))
        #expect(rules.reason(toBlock: "https://x.com/home") == .site("x.com"))
        #expect(rules.reason(toBlock: "https://notreddit.com/") == nil)
        #expect(rules.reason(toBlock: "https://search.com/?q=World%20Cup+scores") == .keyword("world cup"))
        #expect(rules.reason(toBlock: "https://video.com/watch", title: "WORLD-CUP highlights") == .keyword("world cup"))
        #expect(rules.reason(toBlock: "https://about.com/") == nil)
        #expect(rules.reason(toBlock: "https://www.adult.example/") == .adultContent)
        #expect(rules.reason(toBlock: "file:///Applications/Willpower.app/blocked.html#site=reddit.com") == nil)
    }

    @Test func keywordsAreNormalized() {
        #expect(KeywordParser.keywords(in: "Cricket, World-Cup; ab\nnews, NEWS", existing: ["news"]) == ["cricket", "world cup"])
    }

    // MARK: Apps

    @Test(arguments: [("Instagram", "Instagram"), ("YouTube Music", "YouTube"), ("BBC News", "BBC"), ("FOX News", "Fox News"),
                      ("Guardian", "The Guardian"), ("Disney+", "Disney+"), ("X", "X")])
    func templatesFindApps(app: String, name: String) {
        #expect(AppBlocking.isApp(named: app, oneOf: ["Something Else", name]))
    }

    @Test(arguments: [("Xcode", "X"), ("X-Plane", "X"), ("Final Cut Pro X", "X"), ("Warcraft Rumble", "Rumble"), ("Kickstarter", "Kick"),
                      ("Disney Dreamlight Valley", "Disney+"), ("Fox", "Fox News"), ("", "X"), ("X", "")])
    func templatesLeaveOtherAppsAlone(app: String, name: String) {
        #expect(!AppBlocking.isApp(named: app, oneOf: [name]))
    }

    @Test func appsHaveAMinuteToQuit() {
        let list = BlocklistConfig(name: "Games", domains: [], apps: [BlockedApp(bundleIdentifier: "com.game", name: "Game")])
        for (ago, expected) in [(59.0, Set<String>()), (60.0, ["com.game"])] {
            let state = WillpowerState(blocklists: [list], activeBlocks: [block(list, startedAgo: ago)])
            #expect(DaemonCore.enforcementTargets(for: state, now: now).blockedApps == expected)
        }
    }

    @Test func endingALauncherEndsWhatItStarted() {
        let processes = [
            RunningProcess(pid: 1, parent: 0, identifiers: []),
            RunningProcess(pid: 10, parent: 1, identifiers: ["com.launcher"]),
            RunningProcess(pid: 11, parent: 10, identifiers: []),
            RunningProcess(pid: 12, parent: 11, identifiers: ["com.game"]),
            RunningProcess(pid: 13, parent: 10, identifiers: ["com.apple.finder"], isProtected: true),
            RunningProcess(pid: 20, parent: 1, identifiers: ["com.editor"])
        ]
        #expect(AppBlocking.processesToEnd(processes, blocked: ["com.launcher"]) == [12, 11, 10])
        #expect(AppBlocking.processesToEnd(processes, blocked: ["com.apple.finder", "raviriley.Willpower"]).isEmpty)
    }

    enum Disguise: CaseIterable { case none, editedInfoPlist, insideAFakeFinder }

    @Test(arguments: Disguise.allCases)
    func aBlockedAppIsClosedForReal(disguise: Disguise) async throws {
        // A copy of `sleep` inside an app bundle, renamed so only an identifier gives it away.
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let contents = folder.appending(path: disguise == .insideAFakeFinder ? "Box.app/Homework.app/Contents" : "Homework.app/Contents")
        let executable = contents.appending(path: "MacOS/Homework")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: URL(filePath: "/bin/sleep"), to: executable)
        let identifier = "test.willpower.\(UUID().uuidString)"
        try (["CFBundleIdentifier": disguise == .editedInfoPlist ? "test.homework" : identifier] as NSDictionary).write(to: contents.appending(path: "Info.plist"))
        if disguise == .insideAFakeFinder {
            try (["CFBundleIdentifier": "com.apple.finder"] as NSDictionary).write(to: folder.appending(path: "Box.app/Info.plist"))
        }
        let sign = Process()
        sign.executableURL = URL(filePath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", "--identifier", identifier, executable.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()

        let game = Process()
        game.executableURL = executable
        game.arguments = ["60"]
        try game.run()
        defer { if game.isRunning { game.terminate() } }

        let worker = AppBlockWorker(interval: 0.1)
        worker.setBlockedApps([identifier])
        for _ in 0..<100 where game.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!game.isRunning)
        worker.setBlockedApps([])
    }

    @Test func listsWithOnlyAppsStart() {
        let list = BlocklistConfig(name: "Games", domains: [], apps: [BlockedApp(bundleIdentifier: "com.game", name: "Game")])
        var state = WillpowerState(blocklists: [list])
        _ = DaemonCore.apply(.activateBlocklist(blocklistId: list.id, trigger: .timeBased(TimeBasedTrigger(durationSeconds: 600)), isLocked: true, isLocalOnly: true), to: &state, now: now)
        #expect(state.activeBlocks.first?.apps == list.apps)
        #expect(state.activeBlocks.first?.isLocalOnly == true)
    }

    // MARK: Blocks from other devices

    @Test func adoptedBlocksOnlyGetStricter() {
        let list = BlocklistConfig(name: "A", domains: ["a.com"])
        let local = block(list, duration: 600, isLocked: false)
        var state = WillpowerState(blocklists: [list], activeBlocks: [local])
        _ = DaemonCore.apply(.adoptBlock(block(list, duration: 3_600)), to: &state, now: now)
        #expect(state.activeBlocks.count == 1)
        #expect(state.activeBlocks[0].isLocked && state.activeBlocks[0].expiresAt == now.addingTimeInterval(3_600))
        _ = DaemonCore.apply(.adoptBlock(block(list, duration: 60, isLocked: false)), to: &state, now: now)
        #expect(state.activeBlocks[0].isLocked && state.activeBlocks[0].expiresAt == now.addingTimeInterval(3_600))
        _ = DaemonCore.apply(.adoptBlock(block(BlocklistConfig(name: "B", domains: ["b.com"]), duration: -1)), to: &state, now: now)
        #expect(state.activeBlocks.count == 1)
    }

    // MARK: Hosts file

    @Test func hostsFileIsRepairedAndCleanedUp() throws {
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let original = "127.0.0.1 localhost\n10.0.0.1 nas\n"
        try original.write(toFile: path, atomically: true, encoding: .utf8)
        let manager = HostsManager(path: path, adultDomains: { ["adult.example"] })

        #expect(try manager.apply(names: ["a.com"], blocksAdultContent: true))
        let blocked = try String(contentsOfFile: path, encoding: .utf8)
        #expect(blocked.hasPrefix(original) && blocked.contains("0.0.0.0 a.com\n") && blocked.contains(":: adult.example\n"))
        #expect(try !manager.apply(names: ["a.com"], blocksAdultContent: true))

        try original.write(toFile: path, atomically: true, encoding: .utf8)
        #expect(try manager.apply(names: ["a.com"], blocksAdultContent: true))
        #expect(try String(contentsOfFile: path, encoding: .utf8) == blocked)

        try FileManager.default.removeItem(atPath: path)
        #expect(try manager.apply(names: ["a.com"], blocksAdultContent: true))
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("a.com"))

        try original.write(toFile: path, atomically: true, encoding: .utf8)
        _ = try manager.apply(names: ["a.com"])
        #expect(try manager.apply(names: []))
        #expect(try String(contentsOfFile: path, encoding: .utf8) == original)
    }
}
