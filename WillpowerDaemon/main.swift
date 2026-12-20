import Foundation
import WillpowerKit

private let daemonVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
private let runLoopInterval: TimeInterval = 5.0
private let staleCommandAge: TimeInterval = 30

private let log = DaemonLogger()

log.info("Starting v\(daemonVersion)...")
log.info("PID: \(getpid()), UID: \(getuid())")

if getuid() != 0 {
    log.warning("Not running as root (UID: \(getuid()))")
    log.warning("/etc/hosts modification will fail without root privileges")
    log.warning("Run with sudo or install as LaunchDaemon")
}

log.info("IPC directory: \(IPCManager.ipcDirectory)")

let hostsManager = HostsManager()
let packetFilterManager = PacketFilterManager()
let firewallWorker = FirewallWorker(apply: { [packetFilterManager] targets in
    try packetFilterManager.applyRules(
        blockedDomains: Array(targets.blockedDomains),
        allowedDomains: Array(targets.allowedDomains),
        isAllowListActive: targets.isAllowListActive
    )
}, onError: { [log] error in
    log.error("Firewall update failed; will retry: \(error)")
})
let ipcManager = IPCManager(role: .daemon)
let triggerEvaluator = TriggerEvaluator()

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
ipcManager.updateDaemonHeartbeat()

Task {
    var previousBlockedDomains: Set<String>?
    log.info("Initialized. Entering run loop...")

    while true {
        let now = Date()
        ipcManager.updateDaemonHeartbeat()

        var configChanged = false
        do {
            let (updatedState, changed) = try processCommands(
                ipcManager: ipcManager,
                state: state,
                log: log
            )
            state = updatedState
            configChanged = changed
        } catch {
            log.error("Error processing commands: \(error)")
        }

        state = DaemonCore.performDailyResets(state: state, now: now, calendar: .current)

        state = DaemonCore.evaluateTriggers(
            state: state,
            triggerEvaluator: triggerEvaluator,
            now: now,
            calendar: .current
        )

        state = DaemonCore.cleanupExpiredBlocks(state: state, now: now)

        applyBlocks(
            state: state,
            hostsManager: hostsManager,
            firewallWorker: firewallWorker,
            previousBlockedDomains: &previousBlockedDomains,
            log: log,
            now: now
        )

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
    log: DaemonLogger
) throws -> (WillpowerState, Bool) {
    var mutableState = state
    var configChanged = false
    let commands = try ipcManager.loadPendingCommands()

    guard !commands.isEmpty else { return (state, false) }

    log.info("Processing \(commands.count) command(s)")

    for (wrapper, handle) in commands {
        let commandAge = Date().timeIntervalSince(wrapper.timestamp)
        if commandAge > staleCommandAge {
            log.debug("SKIPPED: Stale command (age: \(Int(commandAge))s) - \(wrapper.command)")
            ipcManager.markCommandProcessed(handle)
            continue
        }

        log.debug("Command: \(wrapper.command)")

        configChanged = DaemonCore.apply(wrapper.command, to: &mutableState, now: Date()) || configChanged

        ipcManager.markCommandProcessed(handle)
    }

    return (mutableState, configChanged)
}

func applyBlocks(
    state: WillpowerState,
    hostsManager: HostsManager,
    firewallWorker: FirewallWorker,
    previousBlockedDomains: inout Set<String>?,
    log: DaemonLogger,
    now: Date
) {
    let targets = DaemonCore.enforcementTargets(for: state, now: now)
    firewallWorker.submit(targets)

    guard previousBlockedDomains != targets.blockedDomains else { return }
    do {
        try hostsManager.applyBlocklistAndFlush(domains: Array(targets.blockedDomains))
        previousBlockedDomains = targets.blockedDomains
    } catch {
        log.error("Hosts file update failed; will retry: \(error)")
    }
}

dispatchMain()
