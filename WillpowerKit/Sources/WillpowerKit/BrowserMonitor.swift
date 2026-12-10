//
//  BrowserMonitor.swift
//  WillpowerKit
//
//  Created by Ravi Riley on 12/29/25.
//

import Foundation
import AppKit

private let logger = WillpowerLogger.browser

/// Monitors browser tabs for URL patterns using AppleScript
public actor BrowserMonitor {

    // MARK: - Types

    /// Supported browsers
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

        /// AppleScript to get the active tab URL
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
                // These browsers expose the active tab through the same AppleScript model
                return """
                tell application "\(rawValue)"
                    if (count of windows) > 0 then
                        return URL of active tab of front window
                    end if
                end tell
                return ""
                """

            case .arc:
                // Arc has a slightly different model
                return """
                tell application "Arc"
                    if (count of windows) > 0 then
                        return URL of active tab of front window
                    end if
                end tell
                return ""
                """

            case .firefox:
                // Firefox doesn't support AppleScript well, but we can try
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

    /// Represents a browser tab snapshot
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

    // MARK: - Properties

    private var isMonitoring = false
    private var monitoringTask: Task<Void, Never>?
    private var patterns: [URLPattern] = []
    private let pollingInterval: TimeInterval = 1.0

    /// Last seen URL to avoid counting the same page visit multiple times
    private var lastSeenURLs: [Browser: String] = [:]

    /// Minimum time between counting visits to the same URL (seconds)
    private let deduplicationInterval: TimeInterval = 30.0

    /// Last visit time per pattern for deduplication
    private var lastVisitTimes: [UUID: Date] = [:]

    /// Callback when a pattern match is detected
    public var onPatternMatch: (@Sendable (URLPattern) async -> Void)?

    // MARK: - Initialization

    public init() {}

    // MARK: - Callback Setup

    /// Set the callback for pattern matches (must be called from within actor context)
    public func setOnPatternMatch(_ callback: (@Sendable (URLPattern) async -> Void)?) {
        self.onPatternMatch = callback
    }

    // MARK: - Configuration

    /// Configure URL patterns to monitor
    public func setPatterns(_ patterns: [URLPattern]) {
        self.patterns = patterns
    }
    // MARK: - Monitoring Control

    /// Start monitoring browsers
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

    /// Stop monitoring
    public func stopMonitoring() {
        isMonitoring = false
        monitoringTask?.cancel()
        monitoringTask = nil
        logger.info("Stopped monitoring")
    }

    /// Check if monitoring is active
    public func isActive() -> Bool {
        return isMonitoring
    }

    // MARK: - Browser Interaction

    /// Get active tab from a specific browser (one-shot)
    public nonisolated func getActiveTab(browser: Browser) async -> BrowserTab? {
        guard isAppRunning(browser) else { return nil }

        guard let url = executeAppleScript(browser.urlAppleScript),
              !url.isEmpty else {
            return nil
        }

        return BrowserTab(browser: browser, url: url)
    }

    // MARK: - Private Polling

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

            // Check deduplication - don't count same URL visit too frequently
            if let lastVisit = lastVisitTimes[pattern.id],
               now.timeIntervalSince(lastVisit) < deduplicationInterval {
                continue
            }

            // Also check if URL changed for this browser
            if lastSeenURLs[tab.browser] == tab.url {
                // Same URL as last poll, don't count
                continue
            }

            // Record the visit
            await recordVisit(for: pattern)
        }

        // Update last seen URL for this browser
        lastSeenURLs[tab.browser] = tab.url
    }

    private func recordVisit(for pattern: URLPattern) async {
        lastVisitTimes[pattern.id] = Date()
        logger.debug("Visit recorded: \(pattern.pattern)")
        await onPatternMatch?(pattern)
    }

    // MARK: - AppleScript Execution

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
            // Don't log errors for browsers that aren't scriptable or not running
            let errorNumber = error["NSAppleScriptErrorNumber"] as? Int ?? 0
            if errorNumber != -600 && errorNumber != -1708 {  // Not running / not scriptable
                logger.error("AppleScript error: \(error)")
            }
            return nil
        }

        return result.stringValue
    }
}
