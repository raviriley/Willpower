#if os(macOS)
import Foundation
import AppKit
import ApplicationServices

private let logger = WillpowerLogger.browser

public actor BrowserMonitor {

    public enum Browser: String, CaseIterable, Sendable {
        case safari = "Safari"
        case chrome = "Google Chrome"
        case chromium = "Chromium"
        case brave = "Brave Browser"
        case arc = "Arc"
        case ardia = "Ardia"
        case edge = "Microsoft Edge"
        case firefox = "Firefox"

        public var bundleIdentifier: String {
            switch self {
            case .safari: return "com.apple.Safari"
            case .chrome: return "com.google.Chrome"
            case .chromium: return "org.chromium.Chromium"
            case .brave: return "com.brave.Browser"
            case .arc: return "company.thebrowser.Browser"
            case .ardia: return "com.ardia.browser"
            case .edge: return "com.microsoft.edgemac"
            case .firefox: return "org.mozilla.firefox"
            }
        }

        /// Open browsers whose tabs the user keeps Willpower from reading.
        public static func deniedAndRunning() async -> [Browser] {
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            let open = allCases.filter { running.contains($0.bundleIdentifier) }
            let statuses = await BrowserMonitor.statuses(of: open)
            return open.filter { statuses[$0]?.access == .denied }
        }

        private var currentTab: String {
            switch self {
            case .safari, .firefox: return "current tab of front window"
            case .chrome, .chromium, .brave, .arc, .ardia, .edge: return "active tab of front window"
            }
        }

        /// Returns the tab's address and title on separate lines. Firefox has little AppleScript support, so it may return nothing.
        var tabAppleScript: String {
            withTimeout("""
            tell application "\(rawValue)"
                if (count of windows) > 0 then
                    set theTab to \(currentTab)
                    set theTitle to ""
                    try
                        set theTitle to \(self == .safari ? "name" : "title") of theTab
                    end try
                    return (URL of theTab) & linefeed & theTitle
                end if
            end tell
            return ""
            """)
        }

        func openAppleScript(address: URL) -> String {
            withTimeout("""
            tell application "\(rawValue)"
                if (count of windows) > 0 then
                    set URL of \(currentTab) to \(Self.quoted(address.absoluteString))
                end if
            end tell
            """)
        }

        /// Returns the address of every tab that starts with `prefix`, one per line, each after the numbers of its window and tab.
        /// It asks for the addresses of a whole window at once, because a question per tab is slow with many tabs.
        func findTabsAppleScript(prefix: String) -> String {
            withTimeout("""
            set found to ""
            tell application "\(rawValue)"
                repeat with w from 1 to (count of windows)
                    try
                        set addresses to URL of tabs of window w
                        repeat with t from 1 to (count of addresses)
                            set theAddress to item t of addresses
                            if theAddress is not missing value and theAddress starts with \(Self.quoted(prefix)) then
                                set found to found & w & " " & t & " " & theAddress & linefeed
                            end if
                        end repeat
                    end try
                end repeat
            end tell
            return found
            """)
        }

        /// Opens `address` in a tab, unless the tab at that place changed since `tab` was found.
        func replaceAppleScript(_ tab: FoundTab, with address: URL) -> String {
            withTimeout("""
            tell application "\(rawValue)"
                set theTab to tab \(tab.index) of window \(tab.window)
                if URL of theTab is \(Self.quoted(tab.address)) then set URL of theTab to \(Self.quoted(address.absoluteString))
            end tell
            """)
        }

        /// Websites choose their addresses, so one must not end the text early and run as a script.
        static func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }

        /// AppleScript waits two minutes for a browser that hangs or whose permission question is still open.
        /// Meanwhile, nobody would watch the tabs of the others.
        private func withTimeout(_ script: String) -> String {
            """
            with timeout of 2 seconds
            \(script)
            end timeout
            """
        }
    }

    /// A tab in any window, by its place.
    struct FoundTab: Equatable {
        let window: Int
        let index: Int
        let address: String

        /// Reads one line from `findTabsAppleScript`.
        init?(line: Substring) {
            let parts = line.split(separator: " ", maxSplits: 2)
            guard parts.count == 3, let window = Int(parts[0]), let index = Int(parts[1]) else { return nil }
            self.window = window
            self.index = index
            address = String(parts[2])
        }
    }

    private static let accessQueue = DispatchQueue(label: "Willpower.browser-access", qos: .userInitiated)

    /// While macOS asks the user whether any app may control a browser, it answers nobody about that
    /// browser. On the main thread, that would freeze the app until the user decides.
    public nonisolated static func statuses(of browsers: [Browser]) async -> [Browser: BrowserStatus] {
        await withCheckedContinuation { continuation in
            accessQueue.async {
                continuation.resume(returning: Dictionary(uniqueKeysWithValues: browsers.map {
                    ($0, status(of: $0, askUser: false))
                }))
            }
        }
    }

    /// Has macOS ask the user whether Willpower may control the browser. macOS asks only once, and only
    /// about an open browser, so this opens a closed one behind the other windows. Returns after the user answers.
    public nonisolated static func requestAccess(to browser: Browser) async -> BrowserStatus {
        let isRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == browser.bundleIdentifier }
        if !isRunning, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleIdentifier) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            do {
                _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
            } catch {
                logger.error("Could not open \(browser.rawValue) to check access: \(error.localizedDescription)")
            }
        }
        return await withCheckedContinuation { continuation in
            accessQueue.async { continuation.resume(returning: status(of: browser, askUser: true)) }
        }
    }

    /// Call it on `accessQueue`, which also keeps two answers from being saved at once.
    private nonisolated static func status(of browser: Browser, askUser: Bool) -> BrowserStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: browser.bundleIdentifier)
        let reply = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, askUser)
        return BrowserAccessMemory(defaults: .standard).status(of: browser.bundleIdentifier, reply: reply)
    }

    public struct BrowserTab: Sendable {
        public let browser: Browser
        public let url: String
        public let title: String
        public let timestamp: Date

        public init(browser: Browser, url: String, title: String = "", timestamp: Date = Date()) {
            self.browser = browser
            self.url = url
            self.title = title
            self.timestamp = timestamp
        }
    }

    private var isMonitoring = false
    private var monitoringTask: Task<Void, Never>?
    private var patterns: [URLPattern] = []
    private var tabRules: TabRules?
    private var blockedPage: URL?
    private let pollingInterval: TimeInterval = 1.0

    private var lastSeenURLs: [Browser: String] = [:]
    /// The address each browser was last sent away from, to notice when it refuses the block page.
    private var redirected: [Browser: String] = [:]
    private var returnTask: Task<Void, Never>?

    /// The last known answers. The poll never waits for new ones, because macOS can hold them back.
    private var knownStatuses: [Browser: BrowserStatus] = [:]
    private var isCheckingStatuses = false

    private let deduplicationInterval: TimeInterval = 30.0

    /// Uptime of the last visit, because the user can move the clock and stop every count.
    private var lastVisitTimes: [UUID: TimeInterval] = [:]

    public var onPatternMatch: (@Sendable (URLPattern) async -> Void)?

    public init() {}

    public func setOnPatternMatch(_ callback: (@Sendable (URLPattern) async -> Void)?) {
        self.onPatternMatch = callback
    }

    public func setPatterns(_ patterns: [URLPattern]) {
        self.patterns = patterns
    }

    /// Sends tabs that `rules` cover to `page`. Pass nil to stop.
    public func setTabRules(_ rules: TabRules?, blockedPage page: URL?) {
        tabRules = rules
        blockedPage = page
    }

    /// Sends every tab on `page` back to its website, unless `rules` still cover it. Works while monitoring is off.
    /// It waits first, because the firewall and the browser need a moment to notice that a website is open again.
    public func returnTabs(notCoveredBy rules: TabRules, blockedPage page: URL, after delay: Duration = .seconds(3)) {
        returnTask?.cancel()
        returnTask = Task {
            try? await Task.sleep(for: delay)
            let running = Browser.allCases.filter(isAppRunning)
            let statuses = await Self.statuses(of: running)
            for browser in running where statuses[browser]?.canReadTabs == true {
                guard !Task.isCancelled else { return }
                let lines = executeAppleScript(browser.findTabsAppleScript(prefix: page.absoluteString)) ?? ""
                for tab in lines.split(separator: "\n").compactMap(FoundTab.init) {
                    guard let shown = BlockPage(address: tab.address, file: page), !rules.covers(shown),
                          let address = shown.address(file: page, hasEnded: true) else { continue }
                    _ = executeAppleScript(browser.replaceAppleScript(tab, with: address))
                    logger.info("Sent a tab back to its website")
                }
            }
        }
    }

    public func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        monitoringTask = Task {
            while !Task.isCancelled {
                await self.pollBrowsers()

                let interval = self.pollingInterval
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }

        logger.info("Started monitoring with \(self.pollingInterval)s interval")
    }

    public func stopMonitoring() {
        isMonitoring = false
        monitoringTask?.cancel()
        monitoringTask = nil
        logger.info("Stopped monitoring")
    }

    public func isActive() -> Bool {
        return isMonitoring
    }

    public nonisolated func getActiveTab(browser: Browser) async -> BrowserTab? {
        guard isAppRunning(browser) else { return nil }

        guard let lines = executeAppleScript(browser.tabAppleScript)?.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false),
              let url = lines.first, !url.isEmpty else {
            return nil
        }

        return BrowserTab(browser: browser, url: String(url), title: lines.count > 1 ? String(lines[1]) : "")
    }

    private func pollBrowsers() async {
        // Reading a tab makes macOS ask for permission. Plain site blocks work without it, so only
        // triggers and keywords, which need tabs, may cause the question.
        let needsTabs = !patterns.isEmpty || tabRules?.hasKeywords == true
        let running = Browser.allCases.filter(isAppRunning)
        // Also when tabs are read anyway, so Settings knows the answer once the browser is closed.
        refreshKnownStatuses(of: running)

        for browser in running {
            guard needsTabs || knownStatuses[browser]?.canReadTabs == true else { continue }

            if let tab = await getActiveTab(browser: browser) {
                await checkPatternMatches(for: tab)
                redirectIfBlocked(tab)
            }
        }
    }

    private func refreshKnownStatuses(of browsers: [Browser]) {
        guard !isCheckingStatuses else { return }
        isCheckingStatuses = true
        Task {
            knownStatuses = await Self.statuses(of: browsers)
            isCheckingStatuses = false
        }
    }

    private func checkPatternMatches(for tab: BrowserTab) async {
        let uptime = ProcessInfo.processInfo.systemUptime

        for pattern in patterns {
            guard pattern.matches(url: tab.url) else { continue }

            if let lastVisit = lastVisitTimes[pattern.id],
               uptime - lastVisit < deduplicationInterval {
                continue
            }

            if lastSeenURLs[tab.browser] == tab.url {
                continue
            }

            await recordVisit(for: pattern)
        }

        lastSeenURLs[tab.browser] = tab.url
    }

    private func redirectIfBlocked(_ tab: BrowserTab) {
        guard let blockedPage, let reason = tabRules?.reason(toBlock: tab.url, title: tab.title) else {
            redirected[tab.browser] = nil
            return
        }
        let page = BlockPage(reason: reason, origin: tab.url).address(file: blockedPage)
        // A tab still on the same address a second later means the browser would not open a local file.
        let wasRefused = redirected[tab.browser] == tab.url
        guard let address = wasRefused ? URL(string: "about:blank") : page else { return }
        redirected[tab.browser] = tab.url
        _ = executeAppleScript(tab.browser.openAppleScript(address: address))
        logger.info("Sent a blocked tab to the block page")
    }

    private func recordVisit(for pattern: URLPattern) async {
        lastVisitTimes[pattern.id] = ProcessInfo.processInfo.systemUptime
        logger.debug("Visit recorded: \(pattern.pattern)")
        await onPatternMatch?(pattern)
    }

    private nonisolated func isAppRunning(_ browser: Browser) -> Bool {
        return NSWorkspace.shared.runningApplications.contains { app in
            app.bundleIdentifier == browser.bundleIdentifier
        }
    }

    private nonisolated func executeAppleScript(_ script: String) -> String? {
        var error: NSDictionary?
        guard let appleScript = NSAppleScript(source: script) else {
            return nil
        }

        let result = appleScript.executeAndReturnError(&error)

        if let error {
            let errorNumber = error["NSAppleScriptErrorNumber"] as? Int ?? 0
            if errorNumber != -600 && errorNumber != -1708 {  // Not running / not scriptable
                logger.error("AppleScript error: \(error)")
            }
            return nil
        }

        return result.stringValue
    }
}
#endif
