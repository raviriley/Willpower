import Foundation
import WillpowerKit

// MARK: - Configuration

private let daemonVersion = "1.0.11"
private let runLoopInterval: TimeInterval = 5.0
private let heartbeatInterval: TimeInterval = 5.0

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
let ipcManager = IPCManager(role: .daemon)  // Use daemon role for tighter permissions
let triggerEvaluator = TriggerEvaluator()

/// Track previous blocked/allowed domains to detect changes (must be before dispatchMain)
/// nil = never synced (force initial sync), empty = synced with no domains
var previousBlockedDomains: Set<String>?
var previousAllowedDomains: Set<String>?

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

// Start async operations
Task {
    log.info("Initialized. Entering run loop...")

    // Main run loop
    var lastHeartbeat = Date()

    while true {
        let now = Date()

        // Update heartbeat periodically
        if now.timeIntervalSince(lastHeartbeat) >= heartbeatInterval {
            ipcManager.updateDaemonHeartbeat()
            lastHeartbeat = now
        }

        // Process pending commands from app (includes visit reports)
        // Isolated so failures (e.g. undecodable commands) don't block daily resets or trigger evaluation
        var configChanged = false
        do {
            let (updatedState, changed) = try await processCommands(
                ipcManager: ipcManager,
                state: state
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
        do {
            try applyBlocks(
                state: state,
                hostsManager: hostsManager,
                packetFilterManager: packetFilterManager,
                now: now
            )

            // Save state (backup only when config changed to preserve blocklist/trigger data)
            try ipcManager.saveState(state, backupFirst: configChanged)
        } catch {
            log.error("Error in run loop: \(error)")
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
    state: WillpowerState
) async throws -> (WillpowerState, Bool) {
    var mutableState = state
    var configChanged = false  // Track if blocklists/triggers changed
    let commands = try ipcManager.loadPendingCommands()

    guard !commands.isEmpty else { return (state, false) }

    log.info("Processing \(commands.count) command(s)")

    for wrapper in commands {
        // Skip stale commands older than 30 seconds to prevent replay of old commands
        let commandAge = Date().timeIntervalSince(wrapper.timestamp)
        if commandAge > 30 {
            log.debug("SKIPPED: Stale command (age: \(Int(commandAge))s) - \(wrapper.command)")
            try ipcManager.markCommandProcessed(wrapper.id)
            continue
        }

        log.debug("Command: \(wrapper.command)")

        configChanged = DaemonCore.apply(wrapper.command, to: &mutableState, now: Date()) || configChanged

        try ipcManager.markCommandProcessed(wrapper.id)
    }

    return (mutableState, configChanged)
}

// MARK: - Dual-Layer Blocking (Hosts + PF Firewall)

func applyBlocks(
    state: WillpowerState,
    hostsManager: HostsManager,
    packetFilterManager: PacketFilterManager,
    now: Date
) throws {
    let targets = DaemonCore.enforcementTargets(for: state, now: now)
    let blockedDomains = targets.blockedDomains
    let allowedDomains = targets.allowedDomains
    let isAllowListActive = targets.isAllowListActive

    // Check if anything changed (nil = never synced, always sync on first run)
    if let prevBlocked = previousBlockedDomains,
       let prevAllowed = previousAllowedDomains,
       blockedDomains == prevBlocked && allowedDomains == prevAllowed {
        return  // No change, skip updates
    }

    log.info("Block state changed. Blocking \(blockedDomains.count) domain(s), allowing \(allowedDomains.count) domain(s), allowList=\(isAllowListActive)")

    // Track success of each layer so we can retry on next iteration if either fails
    var allLayersSucceeded = true

    // LAYER 1: Hosts file blocking (block-mode domains only — allow list handled by PF)
    do {
        try hostsManager.applyBlocklistAndFlush(domains: Array(blockedDomains))
        log.info("Layer 1: Hosts file updated")
    } catch HostsManager.HostsError.permissionDenied {
        log.error("Layer 1: Hosts file - permission denied (not running as root)")
        allLayersSucceeded = false
    } catch {
        log.error("Layer 1: Hosts file error - \(error)")
        allLayersSucceeded = false
    }

    // LAYER 2: PF firewall (unified rules for both block and allow modes)
    do {
        try packetFilterManager.applyRules(
            blockedDomains: Array(blockedDomains),
            allowedDomains: Array(allowedDomains),
            isAllowListActive: isAllowListActive
        )
        log.info("Layer 2: PF firewall rules applied")
    } catch PacketFilterManager.PFError.permissionDenied {
        log.error("Layer 2: PF firewall - permission denied (not running as root)")
        allLayersSucceeded = false
    } catch {
        log.error("Layer 2: PF firewall error - \(error)")
        allLayersSucceeded = false
    }

    // Only update tracking if both layers succeeded.
    // If either failed, leave tracking stale so the next iteration
    // re-enters this function and retries both layers.
    if allLayersSucceeded {
        previousBlockedDomains = blockedDomains
        previousAllowedDomains = allowedDomains
    }
}
