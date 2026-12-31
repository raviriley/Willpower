import Foundation
import WillpowerKit

private let daemonVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
private let runLoopInterval: TimeInterval = 5.0

private let log = DaemonLogger()

log.info("Starting v\(daemonVersion)...")
log.info("PID: \(getpid()), UID: \(getuid())")

if getuid() != 0 {
    log.warning("Not running as root (UID: \(getuid()))")
    log.warning("/etc/hosts modification will fail without root privileges")
    log.warning("Run with sudo or install as LaunchDaemon")
}

log.info("IPC directory: \(IPCManager.ipcDirectory)")

let appBlockWorker = AppBlockWorker()
let networkClock = NetworkClock()
let packetFilterManager = PacketFilterManager()
let firewallWorker = FirewallWorker(apply: { [packetFilterManager] targets in
    try packetFilterManager.applyRules(
        blockedDomains: Array(targets.blockedDomains),
        allowedDomains: Array(targets.allowedDomains),
        isAllowListActive: targets.isAllowListActive,
        blocksAdultContent: targets.blocksAdultContent
    )
}, isIntact: { [packetFilterManager] in
    packetFilterManager.isIntact()
}, forget: { [packetFilterManager] in
    packetFilterManager.forgetLoadedRules()
}, onError: { [log] error in
    log.error("Firewall update failed; will retry: \(error)")
})
let ipcManager = IPCManager(role: .daemon)
let adultDomainsCopy = URL(fileURLWithPath: ipcManager.privateDirectory + "/" + AdultDomains.fileName)
let hostsManager = HostsManager(adultDomains: { [copy = adultDomainsCopy, daemonVersion] in
    AdultDomains.load(copy: copy, version: daemonVersion)
})

// NOTE: BrowserMonitor runs in the app, not the daemon.
// The daemon runs as root and doesn't have access to user's GUI session
// or Automation permissions needed for AppleScript browser monitoring.

guard ipcManager.isAvailable else {
    log.fault("IPC not available - ensure directory permissions are correct")
    exit(1)
}

var state = ipcManager.loadStateOrDefault()
state.daemonVersion = daemonVersion
log.info("Loaded state: \(state.blocklists.count) blocklists, \(state.activeBlocks.count) active blocks")

do {
    try ipcManager.saveState(state)
} catch {
    log.error("Error saving state: \(error)")
}
let app = AppKeeper.app
var appKeeper = AppKeeper()
ipcManager.updateDaemonHeartbeat()

Task {
    log.info("Initialized. Entering run loop...")

    while true {
        let reading = ClockReading.current()
        let now = state.advanceClock(reading: reading, network: await networkClock.takeTime()).now
        await networkClock.refresh(isUrgent: state.clock?.isVerified != true)
        if abs(state.clockOffset) > TrustedClock.tolerance {
            log.debug("System clock is \(Int(-state.clockOffset))s off trusted time")
        }

        ipcManager.updateDaemonHeartbeat()

        var configChanged = false
        do {
            let (updatedState, changed) = try processCommands(
                ipcManager: ipcManager,
                state: state,
                now: now,
                log: log
            )
            state = updatedState
            configChanged = changed
        } catch {
            log.error("Error processing commands: \(error)")
        }

        configChanged = DaemonCore.tick(
            &state,
            now: now,
            calendar: TrustedClock.calendar(timeZone: state.clock?.timeZone ?? reading.timeZone),
            alternates: state.clock.map { TrustedClock.alternateContexts($0, reading: reading) } ?? []
        ) || configChanged

        applyBlocks(state: state, now: now, log: log)
        keepAppOpen(state: state, now: now, uptime: reading.uptime, log: log)

        do {
            try ipcManager.saveState(state, backupFirst: configChanged)
        } catch {
            log.error("Error saving state: \(error)")
        }

        try? await Task.sleep(nanoseconds: UInt64(runLoopInterval * 1_000_000_000))
    }
}

func processCommands(
    ipcManager: IPCManager,
    state: WillpowerState,
    now: Date,
    log: DaemonLogger
) throws -> (WillpowerState, Bool) {
    var mutableState = state
    var configChanged = false
    let commands = try ipcManager.loadPendingCommands()

    guard !commands.isEmpty else { return (state, false) }

    log.info("Processing \(commands.count) command(s)")

    for (wrapper, handle) in commands {
        let systemTime = Date()
        if wrapper.isStale(now: systemTime) {
            log.debug("SKIPPED: Stale command (age: \(Int(systemTime.timeIntervalSince(wrapper.timestamp)))s) - \(wrapper.command)")
            ipcManager.markCommandProcessed(handle)
            continue
        }

        log.debug("Command: \(wrapper.command)")

        configChanged = DaemonCore.apply(wrapper.command, to: &mutableState, now: now) || configChanged

        ipcManager.markCommandProcessed(handle)
    }

    return (mutableState, configChanged)
}

/// Only the app can watch browser tabs, so quitting it would end keyword blocks and visit limits.
@MainActor
func keepAppOpen(state: WillpowerState, now: Date, uptime: TimeInterval, log: DaemonLogger) {
    guard let app else { return }
    let isNeeded = DaemonCore.needsApp(state, now: now)
    guard appKeeper.shouldOpen(isNeeded: isNeeded, isRunning: isNeeded && AppKeeper.isRunning(app), uptime: uptime) else { return }
    log.info("Opening Willpower because a running block needs it")
    do {
        try AppKeeper.open(app)
    } catch {
        log.error("Could not open Willpower: \(error)")
    }
}

func applyBlocks(state: WillpowerState, now: Date, log: DaemonLogger) {
    var targets = DaemonCore.enforcementTargets(for: state, now: now)
    targets.closeAdultSites(listedIn: AdultDomains.defaultURL)
    targets.closeAdultSites(listedIn: adultDomainsCopy)
    appBlockWorker.setBlockedApps(targets.blockedApps)

    // The firewall cuts open connections. The names have to be blocked by then, or a browser connects again.
    // If blocking them failed at first, the firewall cuts once more when it works.
    var isLate = false
    do {
        isLate = try hostsManager.update(names: targets.hostNames, blocksAdultContent: targets.blocksAdultContent)
    } catch {
        log.error("Hosts file update failed; will retry: \(error)")
    }
    firewallWorker.submit(targets.firewallTargets, reload: isLate)
}

dispatchMain()
