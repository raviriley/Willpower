import Foundation
import AppKit
import ApplicationServices

private let logger = WillpowerLogger.browser

public enum BrowserAccess: Sendable {
    case allowed
    case denied
    case notAskedYet
    case notRunning
}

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

        public var urlAppleScript: String {
            switch self {
            case .safari:
                return """
                tell application "Safari"
                    if (count of windows) > 0 then
                        return URL of current tab of front window
                    end if
                end tell
                return ""
                """

            case .chrome, .chromium, .brave, .edge, .ardia:
                return """
                tell application "\(rawValue)"
                    if (count of windows) > 0 then
                        return URL of active tab of front window
                    end if
                end tell
                return ""
                """

            case .arc:
                return """
                tell application "Arc"
                    if (count of windows) > 0 then
                        return URL of active tab of front window
                    end if
                end tell
                return ""
                """

            case .firefox:
                // Firefox doesn't support AppleScript well
                return """
                tell application "Firefox"
                    if (count of windows) > 0 then
                        return URL of current tab of front window
                    end if
                end tell
                return ""
                """
            }
        }
    }

    public nonisolated static func access(for browser: Browser) -> BrowserAccess {
        let target = NSAppleEventDescriptor(bundleIdentifier: browser.bundleIdentifier)
        let status = AEDeterminePermissionToAutomateTarget(
            target.aeDesc, typeWildCard, typeWildCard, false
        )
        switch status {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAskedYet
        case OSStatus(procNotFound): return .notRunning
        default:
            logger.error("Unexpected Automation status for \(browser.rawValue): \(status)")
            return .notAskedYet
        }
    }

    public struct BrowserTab: Sendable {
        public let browser: Browser
        public let url: String
        public let timestamp: Date

        public init(browser: Browser, url: String, timestamp: Date = Date()) {
            self.browser = browser
            self.url = url
            self.timestamp = timestamp
        }
    }

    private var isMonitoring = false
    private var monitoringTask: Task<Void, Never>?
    private var patterns: [URLPattern] = []
    private let pollingInterval: TimeInterval = 1.0

    private var lastSeenURLs: [Browser: String] = [:]

    private let deduplicationInterval: TimeInterval = 30.0

    private var lastVisitTimes: [UUID: Date] = [:]

    public var onPatternMatch: (@Sendable (URLPattern) async -> Void)?

    public init() {}

    public func setOnPatternMatch(_ callback: (@Sendable (URLPattern) async -> Void)?) {
        self.onPatternMatch = callback
    }

    public func setPatterns(_ patterns: [URLPattern]) {
        self.patterns = patterns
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

        guard let url = executeAppleScript(browser.urlAppleScript),
              !url.isEmpty else {
            return nil
        }

        return BrowserTab(browser: browser, url: url)
    }

    private func pollBrowsers() async {
        for browser in Browser.allCases {
            guard isAppRunning(browser) else { continue }

            if let tab = await getActiveTab(browser: browser) {
                await checkPatternMatches(for: tab)
            }
        }
    }

    private func checkPatternMatches(for tab: BrowserTab) async {
        let now = Date()

        for pattern in patterns {
            guard pattern.matches(url: tab.url) else { continue }

            if let lastVisit = lastVisitTimes[pattern.id],
               now.timeIntervalSince(lastVisit) < deduplicationInterval {
                continue
            }

            if lastSeenURLs[tab.browser] == tab.url {
                continue
            }

            await recordVisit(for: pattern)
        }

        lastSeenURLs[tab.browser] = tab.url
    }

    private func recordVisit(for pattern: URLPattern) async {
        lastVisitTimes[pattern.id] = Date()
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
