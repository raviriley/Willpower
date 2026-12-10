import Foundation
import WillpowerKit

// MARK: - Configuration

private let daemonVersion = "1.0.11"
private let runLoopInterval: TimeInterval = 5.0

// MARK: - Logging

/// Unified daemon logger using os_log with stdout fallback for launchd
private let log = DaemonLogger()

// MARK: - Main Entry Point

log.info("Starting v\(daemonVersion)...")
log.info("PID: \(getpid()), UID: \(getuid())")

// Check if running as root (required for /etc/hosts modification)
if getuid() != 0 {
    log.warning("Not running as root (UID: \(getuid()))")
    log.warning("/etc/hosts modification will fail without root privileges")
    log.warning("Run with sudo or install as LaunchDaemon")
}

log.info("IPC directory: \(IPCManager.ipcDirectory)")

// Initialize components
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
let ipcManager = IPCManager(role: .daemon)  // Use daemon role for tighter permissions
let triggerEvaluator = TriggerEvaluator()

// NOTE: BrowserMonitor runs in the app, not the daemon.
// The daemon runs as root and doesn't have access to user's GUI session
// or Automation permissions needed for AppleScript browser monitoring.
// The app reports visits via IPC using the .reportVisit command.

// Check IPC availability
guard ipcManager.isAvailable else {
    log.fault("IPC not available - ensure directory permissions are correct")
    exit(1)
}

// Load initial state or create default
var state = ipcManager.loadStateOrDefault()
state.daemonVersion = daemonVersion
log.info("Loaded state: \(state.blocklists.count) blocklists, \(state.activeBlocks.count) active blocks")

do {
    try ipcManager.saveState(state)
} catch {
    log.error("Error saving state: \(error)")
}
ipcManager.updateDaemonHeartbeat()

// Start async operations
Task {
    // nil = never synced (force initial sync), empty = synced with no domains
    var previousBlockedDomains: Set<String>?
    log.info("Initialized. Entering run loop...")

    while true {
        let now = Date()
        ipcManager.updateDaemonHeartbeat()

        // Process pending commands from app (includes visit reports)
        // Isolated so failures (e.g. undecodable commands) don't block daily resets or trigger evaluation
        var configChanged = false
        do {
            let (updatedState, changed) = try await processCommands(
                ipcManager: ipcManager,
                state: state,
                log: log
            )
            state = updatedState
            configChanged = changed
        } catch {
            log.error("Error processing commands: \(error)")
        }

        // Reset visit counts at configured daily reset time
        state = DaemonCore.performDailyResets(state: state, now: now, calendar: .current)

        // Evaluate triggers and update blocks
        state = DaemonCore.evaluateTriggers(
            state: state,
            triggerEvaluator: triggerEvaluator,
            now: now,
            calendar: .current
        )

        // Clean up expired blocks
        state = DaemonCore.cleanupExpiredBlocks(state: state, now: now)

        // Apply dual-layer blocking and save state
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

        // Sleep until next iteration
        try? await Task.sleep(nanoseconds: UInt64(runLoopInterval * 1_000_000_000))
    }
}

// Keep the process alive
dispatchMain()

// MARK: - Command Processing

/// Process pending commands and return updated state with config change flag
/// - Returns: Tuple of (updatedState, configurationChanged)
///   configurationChanged is true when blocklists or triggers are modified (create/update/delete)
func processCommands(
    ipcManager: IPCManager,
    state: WillpowerState,
    log: DaemonLogger
) async throws -> (WillpowerState, Bool) {
    var mutableState = state
    var configChanged = false  // Track if blocklists/triggers changed
    let commands = try ipcManager.loadPendingCommands()

    guard !commands.isEmpty else { return (state, false) }

    log.info("Processing \(commands.count) command(s)")

    for (wrapper, handle) in commands {
        // Skip stale commands older than 30 seconds to prevent replay of old commands
        let commandAge = Date().timeIntervalSince(wrapper.timestamp)
        if commandAge > 30 {
            log.debug("SKIPPED: Stale command (age: \(Int(commandAge))s) - \(wrapper.command)")
            try ipcManager.markCommandProcessed(handle)
            continue
        }

        log.debug("Command: \(wrapper.command)")

        configChanged = DaemonCore.apply(wrapper.command, to: &mutableState, now: Date()) || configChanged

        try ipcManager.markCommandProcessed(handle)
    }

    return (mutableState, configChanged)
}

// MARK: - Dual-Layer Blocking (Hosts + PF Firewall)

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
