import DeviceActivity
import Foundation
import ManagedSettings
import WillpowerKit
import os

/// Turns the running blocks into Screen Time settings, and asks iOS to wake Willpower when something has to change.
nonisolated enum PhoneEnforcer {
    private static var store: ManagedSettingsStore { ManagedSettingsStore(named: .init("willpower")) }
    private static let log = Logger(subsystem: WillpowerLogger.appSubsystem, category: "PhoneEnforcer")

    /// Safe to call at any time. Returns false when iOS refused to watch a schedule.
    @discardableResult
    static func enforce(_ data: PhoneData) -> Bool {
        let now = Date().addingTimeInterval(data.state.clockOffset)
        applySettings(data, now: now)
        return planWakes(data, now: now)
    }

    /// True while iOS keeps the date, time, and time zone automatic for Willpower. Turning Screen Time access off clears it.
    static var isTimeAutomatic: Bool { store.dateAndTime.requireAutomaticDateAndTime == true }

    private static func applySettings(_ data: PhoneData, now: Date) {
        let store = store
        let picked = data.apps.enforced
        store.shield.applications = picked.apps.isEmpty ? nil : picked.apps
        store.shield.applicationCategories = picked.categories.isEmpty ? nil : .specific(picked.categories)
        store.shield.webDomains = picked.websites.isEmpty ? nil : picked.websites
        store.shield.webDomainCategories = picked.categories.isEmpty ? nil : .specific(picked.categories)
        var targets = DaemonCore.enforcementTargets(for: data.state, now: now)
        targets.closeAdultSites(listedIn: adultDomains)
        store.webContent.blockedByFilter = webFilter(targets, picked: picked.websites)

        store.application.denyAppRemoval = data.state.mustKeepApps(at: now) ? true : nil
        store.dateAndTime.requireAutomaticDateAndTime = data.state.mustKeepTimeAutomatic(at: now) ? true : nil
    }

    /// Apple's adult filter cannot run beside an allowlist, so an allowlist is checked against Willpower's own list.
    /// Only the app contains it. The extensions sit in `PlugIns` inside the app.
    private static let adultDomains: URL = {
        let bundle = Bundle.main.bundleURL
        let app = bundle.pathExtension == "appex" ? bundle.deletingLastPathComponent().deletingLastPathComponent() : bundle
        return app.appending(path: AdultDomains.fileName)
    }()

    /// `picked` websites are shielded too, which covers them beside an allowlist and when the filter is full.
    private static func webFilter(_ targets: EnforcementTargets, picked: Set<WebDomainToken>) -> WebContentSettings.FilterPolicy? {
        if targets.isAllowListActive {
            let sites = SiteCatalog.screenTimeDomains(allowing: targets.allowedDomains, blocking: targets.blockedDomains)
            return .all(except: Set(sites.map { WebDomain(domain: $0) }))
        }
        let named = SiteCatalog.screenTimeDomains(blocking: targets.blockedDomains, leavingRoomFor: picked.count).domains
        // iOS turns a token back into its domain, so the filter treats it like a website added by name.
        let sites = Set(named.map { WebDomain(domain: $0) }
            + picked.inStableOrder.prefix(SiteCatalog.screenTimeLimit - named.count).map { WebDomain(token: $0) })
        if targets.blocksAdultContent { return .auto(sites, except: []) }
        return sites.isEmpty ? nil : .specific(sites)
    }

    private static func planWakes(_ data: PhoneData, now: Date) -> Bool {
        let center = DeviceActivityCenter()
        let plan = WakePlanner.plan(for: data.state, otherTimes: data.apps.pending.values.map(\.appliesAt), now: now, calendar: .current)
        let watched = Set(center.activities.map(\.rawValue))
        let stale = watched.subtracting(plan.wakes.map(\.name))
        if !stale.isEmpty { center.stopMonitoring(stale.map { DeviceActivityName($0) }) }

        var isComplete = plan.skippedSchedules == 0
        // Starting a stretch that is already watched would wake the extension again, and again.
        for wake in plan.wakes where !watched.contains(wake.name) {
            do {
                try center.startMonitoring(DeviceActivityName(wake.name),
                                           during: DeviceActivitySchedule(intervalStart: wake.start, intervalEnd: wake.end, repeats: wake.repeats))
            } catch {
                log.error("iOS would not watch \(wake.name): \(error.localizedDescription)")
                isComplete = false
            }
        }
        return isComplete
    }
}
