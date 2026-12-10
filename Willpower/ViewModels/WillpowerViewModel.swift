//
//  WillpowerViewModel.swift
//  Willpower
//
//  Created by Ravi Riley on 12/29/25.
//

import Foundation
import WillpowerKit
import AppKit
import os.log

private let logger = WillpowerLogger.viewModel

/// Sidebar navigation categories
enum SidebarCategory: String, CaseIterable, Identifiable {
    case status = "Status"
    case blocklists = "Blocklists"
    case allowlists = "Allowlists"
    case schedules = "Schedules"
    case triggers = "Triggers"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .status: return "gauge.with.dots.needle.33percent"
        case .blocklists: return "list.bullet.rectangle"
        case .allowlists: return "checkmark.shield"
        case .schedules: return "calendar.badge.clock"
        case .triggers: return "eye.trianglebadge.exclamationmark"
        case .settings: return "gear"
        }
    }
}

struct ScheduleSelection: Hashable {
    let blocklistId: UUID
    let triggerId: UUID
}

struct ActivationTarget: Identifiable {
    let listId: UUID
    let mode: BlocklistMode
    var id: UUID { listId }
}


/// Central ViewModel managing all app state
/// Uses IPC when daemon is running, falls back to local storage otherwise
@MainActor
@Observable
final class WillpowerViewModel {

    // MARK: - State

    /// All configured blocklists
    var blocklists: [BlocklistConfig] = []

    /// Independent visit-count triggers (not attached to blocklists)
    var independentTriggers: [IndependentTrigger] = []

    /// Currently active blocks being enforced
    var activeBlocks: [ActiveBlock] = []

    /// Visit tracking records
    var visitRecords: [VisitRecord] = []

    /// Global daily visit counter reset time (hour 0-23)
    var dailyResetHour: Int = 5
    /// Global daily visit counter reset time (minute 0-59)
    var dailyResetMinute: Int = 0

    /// Daemon status
    var daemonHealth: DaemonHealth { daemonManager?.health ?? .notInstalled }
    var isDaemonRunning: Bool { daemonHealth == .running }
    var lastDaemonHeartbeat: Date?
    var daemonVersion: String?

    // MARK: - Browser Monitoring State

    /// Whether browser monitoring is active
    var isBrowserMonitoringActive: Bool = false

    // MARK: - UI State

    var selectedCategory: SidebarCategory = .status
    var selectedBlocklistId: UUID?
    var selectedAllowlistId: UUID?
    var selectedScheduleId: ScheduleSelection?
    var selectedTriggerId: UUID?

    func selectedListId(for mode: BlocklistMode) -> UUID? {
        mode == .block ? selectedBlocklistId : selectedAllowlistId
    }

    func selectList(_ id: UUID?, mode: BlocklistMode) {
        if mode == .block { selectedBlocklistId = id } else { selectedAllowlistId = id }
    }

    func showSchedule(_ schedule: ScheduleSelection) {
        selectedScheduleId = schedule
        selectedCategory = .schedules
    }

    func showTrigger(_ id: UUID) {
        selectedTriggerId = id
        selectedCategory = .triggers
    }
    var activationTarget: ActivationTarget?
    var errorMessage: String?

    // MARK: - Private

    private let ipcManager: IPCManager
    private var syncTimer: Timer?
    private let browserMonitor: BrowserMonitor
    private var hasCheckedDaemonVersion = false
    private var heartbeatWasFresh = false
    private var savedConfigurationDecoded = true
    private var blocklistsDecoded = true
    private var triggersDecoded = true

    /// Reference to DaemonManager for auto-updating daemon on app update
    var daemonManager: DaemonManager?

    /// Local storage key for blocklists (fallback when IPC unavailable)
    private let localBlocklistsKey = "willpower.local.blocklists"
    /// Local storage key for independent triggers
    private let localTriggersKey = "willpower.local.triggers"

    private var hasSavedConfiguration: Bool {
        defaults.data(forKey: localBlocklistsKey) != nil || defaults.data(forKey: localTriggersKey) != nil
    }
    /// Local storage keys for global daily reset time
    private let localDailyResetHourKey = "willpower.local.dailyResetHour"
    private let localDailyResetMinuteKey = "willpower.local.dailyResetMinute"

    /// Tracks blocklist IDs with pending optimistic blocks (not yet confirmed by daemon)
    /// Used to prevent syncState() from overwriting optimistic updates before daemon processes them
    private var pendingOptimisticBlockIds: Set<UUID> = []
    private let defaults: UserDefaults

    // MARK: - Initialization

    init(ipcManager: IPCManager = IPCManager(role: .app), defaults: UserDefaults = .standard) {
        self.ipcManager = ipcManager
        self.defaults = defaults
        self.browserMonitor = BrowserMonitor()

        // Load initial state from local storage
        loadLocalState()

        // Setup browser monitor callback
        Task {
            await setupBrowserMonitorCallback()
        }
    }

    /// Setup the callback for when BrowserMonitor detects a pattern match
    private func setupBrowserMonitorCallback() async {
        await browserMonitor.setOnPatternMatch { [weak self] pattern in
            guard let self else { return }
            // Report visit to daemon via IPC
            do {
                try self.ipcManager.reportVisit(patternId: pattern.id, url: pattern.pattern)
                await logger.debug("Reported visit for pattern: \(pattern.pattern)")
            } catch {
                await logger.error("Failed to report visit: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Local Storage (Fallback)

    private func loadLocalState() {
        if let data = defaults.data(forKey: localBlocklistsKey) {
            do {
                blocklists = try JSONDecoder().decode([BlocklistConfig].self, from: data)
                blocklistsDecoded = true
            } catch {
                blocklistsDecoded = false
                logger.error("Saved blocklists could not be decoded: \(error.localizedDescription)")
            }
        }
        if let data = defaults.data(forKey: localTriggersKey) {
            do {
                independentTriggers = try JSONDecoder().decode([IndependentTrigger].self, from: data)
                triggersDecoded = true
            } catch {
                triggersDecoded = false
                logger.error("Saved triggers could not be decoded: \(error.localizedDescription)")
            }
        }
        savedConfigurationDecoded = blocklistsDecoded && triggersDecoded
        if !savedConfigurationDecoded {
            errorMessage = "Willpower couldn't load your saved lists or triggers. They are unchanged on disk. Use Report a Bug in Settings to tell us."
        }
        if defaults.object(forKey: localDailyResetHourKey) != nil {
            dailyResetHour = defaults.integer(forKey: localDailyResetHourKey)
            dailyResetMinute = defaults.integer(forKey: localDailyResetMinuteKey)
        }
    }

    private func canChangeConfiguration() -> Bool {
        guard savedConfigurationDecoded else {
            errorMessage = "Willpower couldn't load your saved lists or triggers. They are unchanged on disk. Use Report a Bug in Settings to tell us."
            return false
        }
        return true
    }

    private func saveLocalState() {
        guard savedConfigurationDecoded else { return }
        if blocklistsDecoded, let data = try? JSONEncoder().encode(blocklists) {
            defaults.set(data, forKey: localBlocklistsKey)
        }
        if triggersDecoded, let data = try? JSONEncoder().encode(independentTriggers) {
            defaults.set(data, forKey: localTriggersKey)
        }
        defaults.set(dailyResetHour, forKey: localDailyResetHourKey)
        defaults.set(dailyResetMinute, forKey: localDailyResetMinuteKey)
    }

    // MARK: - State Synchronization

    /// Start polling for state updates from daemon
    /// Idempotent - safe to call multiple times
    nonisolated func startStateSync() {
        Task { @MainActor in
            // Prevent duplicate timers - this makes the function idempotent
            guard syncTimer == nil else { return }

            syncState()

            // Start browser monitoring if there are visit-count triggers
            if hasVisitCountTriggers {
                startBrowserMonitoring()
            }

            syncTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncState()
                }
            }
        }
    }

    /// Check if there are any enabled independent visit-count triggers
    private var hasVisitCountTriggers: Bool {
        independentTriggers.contains { $0.isEnabled }
    }

    /// Stop state synchronization
    func stopStateSync() {
        syncTimer?.invalidate()
        syncTimer = nil
    }

    // MARK: - Browser Monitoring

    /// Start browser monitoring for visit-count triggers
    func startBrowserMonitoring() {
        Task {
            // Configure patterns from blocklists
            await configureBrowserMonitorPatterns()

            // Start monitoring
            await browserMonitor.startMonitoring()
            isBrowserMonitoringActive = await browserMonitor.isActive()
            logger.info("Browser monitoring started")
        }
    }

    /// Stop browser monitoring
    func stopBrowserMonitoring() {
        Task {
            await browserMonitor.stopMonitoring()
            isBrowserMonitoringActive = false
            logger.info("Browser monitoring stopped")
        }
    }

    /// Configure browser monitor with URL patterns from all independent triggers
    private func configureBrowserMonitorPatterns() async {
        var patterns: [URLPattern] = []

        for trigger in independentTriggers where trigger.isEnabled {
            patterns.append(contentsOf: trigger.urlPatterns)
        }

        await browserMonitor.setPatterns(patterns)
        logger.debug("Configured browser monitor with \(patterns.count) pattern(s)")
    }

    /// Reconfigure browser monitor when blocklists change
    func reconfigureBrowserMonitor() {
        guard isBrowserMonitoringActive else { return }
        Task {
            await configureBrowserMonitorPatterns()
        }
    }

    /// Sync state from daemon - only syncs runtime state (active blocks, visits)
    /// Blocklists and triggers are managed locally and pushed TO daemon, never pulled FROM.
    func syncState() {
        // Check daemon status
        daemonManager?.refreshStatus()
        lastDaemonHeartbeat = ipcManager.lastDaemonHeartbeat()
        let heartbeatIsFresh = ipcManager.isDaemonAlive()
        if !heartbeatIsFresh {
            heartbeatWasFresh = false
        } else if !heartbeatWasFresh {
            if !hasSavedConfiguration {
                heartbeatWasFresh = true
            } else if savedConfigurationDecoded {
                do {
                    try ipcManager.updateBlocklists(blocklists)
                    try ipcManager.updateIndependentTriggers(independentTriggers)
                    try ipcManager.updateDailyResetTime(hour: dailyResetHour, minute: dailyResetMinute)
                    heartbeatWasFresh = true
                } catch {
                    logger.error("Could not resend configuration after daemon reconnect: \(error.localizedDescription)")
                }
            } else {
                logger.error("Skipping daemon configuration resend because saved configuration could not be decoded")
                heartbeatWasFresh = true
            }
        }

        // Only sync FROM daemon if it's actually running
        if isDaemonRunning {
            let state = ipcManager.loadStateOrDefault()

            // IMPORTANT: Don't sync blocklists/triggers FROM daemon!
            // The app is the source of truth. We push TO daemon, never pull FROM.
            // This prevents daemon's stale state from overwriting optimistic updates.

            // Merge daemon's active blocks with pending optimistic blocks
            let daemonBlocks = state.activeBlocks.filter { !$0.isExpired }
            let daemonBlocklistIds = Set(daemonBlocks.map { $0.blocklistId })

            // Check which optimistic blocks are now confirmed by daemon
            let confirmedIds = pendingOptimisticBlockIds.intersection(daemonBlocklistIds)
            pendingOptimisticBlockIds.subtract(confirmedIds)

            // Build merged block list: daemon blocks + unconfirmed optimistic blocks
            var mergedBlocks = daemonBlocks
            for blocklistId in pendingOptimisticBlockIds {
                // Keep our optimistic block if daemon doesn't have it yet
                if let optimisticBlock = activeBlocks.first(where: { $0.blocklistId == blocklistId && !$0.isExpired }) {
                    mergedBlocks.append(optimisticBlock)
                }
            }

            activeBlocks = mergedBlocks
            visitRecords = state.visitRecords
            daemonVersion = state.daemonVersion

            // Auto-update daemon if version doesn't match app
            if !hasCheckedDaemonVersion, let daemonVer = daemonVersion {
                hasCheckedDaemonVersion = true
                let appVersion = Bundle.main.shortVersion
                if daemonVer != appVersion {
                    logger.info("Daemon version \(daemonVer) differs from app \(appVersion), auto-updating...")
                    daemonManager?.reinstall()
                }
            }
        }
    }

    // MARK: - Blocklist CRUD

    /// Create a new blocklist
    func createBlocklist(name: String, domains: [String]) {
        guard canChangeConfiguration() else { return }
        let cleanedDomains = domains.compactMap { DomainParser.legacyDomain($0) }
        let newBlocklist = BlocklistConfig(name: name, domains: cleanedDomains)

        // Update local state first
        blocklists.append(newBlocklist)
        selectedBlocklistId = newBlocklist.id
        saveLocalState()

        // Try to sync to IPC (best effort)
        syncBlocklistsToIPC()
    }

    /// Create a new allow list
    func createAllowlist(name: String, domains: [String]) {
        guard canChangeConfiguration() else { return }
        let cleanedDomains = domains.compactMap { DomainParser.legacyDomain($0) }
        let newAllowlist = BlocklistConfig(name: name, domains: cleanedDomains, mode: .allow)

        // Update local state first
        blocklists.append(newAllowlist)
        selectedAllowlistId = newAllowlist.id
        saveLocalState()

        // Try to sync to IPC (best effort)
        syncBlocklistsToIPC()
    }

    func exportData() throws -> Data {
        try JSONEncoder().encode(ConfigurationBackup(
            blocklists: blocklists, triggers: independentTriggers, exportedAt: Date()
        ))
    }

    func exportData(to url: URL) throws {
        try exportData().write(to: url, options: .atomic)
    }

    func importData(from url: URL) throws {
        try importData(Data(contentsOf: url))
    }

    func importData(_ data: Data) throws {
        guard canChangeConfiguration() else { return }
        let backup = try JSONDecoder().decode(ConfigurationBackup.self, from: data)
        guard Set(backup.blocklists.map(\.id)).count == backup.blocklists.count,
              Set(backup.triggers.map(\.id)).count == backup.triggers.count else {
            throw ConfigurationImportError.duplicateIDs
        }
        var lists = blocklists
        var triggers = independentTriggers
        var listIDs: [UUID: UUID] = [:]
        var addedListIDs = Set<UUID>()
        var matchedLocalIDs = Set<UUID>()
        for list in backup.blocklists {
            let unmatched = lists.filter { !matchedLocalIDs.contains($0.id) && !addedListIDs.contains($0.id) }
            if let existing = unmatched.first(where: { $0.id == list.id })
                ?? unmatched.first(where: { $0.name == list.name && $0.mode == list.mode }) {
                listIDs[list.id] = existing.id
                matchedLocalIDs.insert(existing.id)
            } else {
                var imported = list
                imported.id = UUID()
                imported.isActive = false
                imported.domains = list.domains.compactMap { DomainParser.legacyDomain($0) }
                listIDs[list.id] = imported.id
                addedListIDs.insert(imported.id)
                lists.append(imported)
            }
        }
        func remap(_ patterns: [URLPattern]) throws -> [URLPattern] {
            try patterns.map { pattern in
                var imported = pattern
                imported.id = UUID()
                if case .activateBlocklist(let oldID) = pattern.blockAction {
                    guard let id = listIDs[oldID] ?? lists.first(where: { $0.id == oldID })?.id else {
                        throw ConfigurationImportError.missingList
                    }
                    imported.blockAction = .activateBlocklist(blocklistId: id)
                }
                return imported
            }
        }
        for index in lists.indices where addedListIDs.contains(lists[index].id) {
            for triggerIndex in lists[index].triggers.indices {
                lists[index].triggers[triggerIndex].id = UUID()
                if let patterns = lists[index].triggers[triggerIndex].visitCount?.urlPatterns {
                    let remapped = try remap(patterns)
                    lists[index].triggers[triggerIndex].visitCount?.urlPatterns = remapped
                }
            }
        }
        for trigger in backup.triggers {
            guard !triggers.contains(where: { $0.id == trigger.id || $0.name == trigger.name }) else { continue }
            var imported = trigger
            imported.urlPatterns = try remap(trigger.urlPatterns)
            triggers.append(imported)
        }
        blocklists = lists
        independentTriggers = triggers
        saveLocalState()
        syncBlocklistsToIPC()
        syncTriggersToIPC()
        reconfigureBrowserMonitor()
        if !isBrowserMonitoringActive && hasVisitCountTriggers {
            startBrowserMonitoring()
        }
    }

    /// Update an existing blocklist
    func updateBlocklist(_ blocklist: BlocklistConfig) {
        guard canChangeConfiguration() else { return }
        guard let index = blocklists.firstIndex(where: { $0.id == blocklist.id }) else { return }

        var updated = blocklist
        updated.updatedAt = Date()

        // Update local state first
        blocklists[index] = updated
        saveLocalState()

        // Try to sync to IPC
        syncBlocklistsToIPC()
    }

    /// Delete a blocklist
    func deleteBlocklist(_ blocklist: BlocklistConfig) {
        guard canChangeConfiguration() else { return }
        if let activeBlock = activeBlocks.first(where: { $0.blocklistId == blocklist.id }),
           activeBlock.isLocked && !activeBlock.isExpired {
            errorMessage = "Cannot delete blocklist with active locked block"
            return
        }

        // Update local state first
        blocklists.removeAll { $0.id == blocklist.id }
        if selectedBlocklistId == blocklist.id { selectedBlocklistId = nil }
        if selectedAllowlistId == blocklist.id { selectedAllowlistId = nil }
        saveLocalState()

        // Try to sync to IPC
        syncBlocklistsToIPC()
    }

    /// Sync current blocklists to IPC (best effort, doesn't fail UI)
    private func syncBlocklistsToIPC() {
        guard savedConfigurationDecoded else { return }
        do {
            try ipcManager.updateBlocklists(blocklists)
            // Also reconfigure browser monitor with new patterns
            reconfigureBrowserMonitor()
            // Note: Don't call syncState() here - it would read stale daemon state
            // and overwrite our optimistic local update. The polling timer handles sync.
        } catch {
            // Log but don't show error to user - local state is saved
            logger.error("IPC sync failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Activation

    /// Activate a blocklist for a duration
    func activateBlocklist(_ blocklist: BlocklistConfig, durationSeconds: Int, isLocked: Bool = true) {
        daemonManager?.refreshStatus()
        guard daemonHealth == .running else {
            errorMessage = "Cannot activate blocklist. \(daemonManager?.recoveryMessage ?? "Open Settings to set up the background helper.")"
            return
        }

        let trigger = TriggerConfig.timeBased(
            TimeBasedTrigger(durationSeconds: durationSeconds)
        )

        // OPTIMISTIC UPDATE: Create local ActiveBlock immediately for instant UI feedback
        // Daemon will confirm/reconcile on next sync (avoids 5-second poll delay)
        let optimisticBlock = ActiveBlock(
            list: blocklist,
            reason: .timeBasedTrigger,
            startedAt: Date(),
            expiresAt: Date().addingTimeInterval(TimeInterval(durationSeconds)),
            isLocked: isLocked
        )

        // Remove any existing block for this blocklist and add the new one
        activeBlocks.removeAll { $0.blocklistId == blocklist.id }
        activeBlocks.append(optimisticBlock)

        // Track as pending until daemon confirms
        pendingOptimisticBlockIds.insert(blocklist.id)

        // Send command to daemon (async - daemon will process on next poll)
        do {
            try ipcManager.activateBlocklist(blocklist.id, trigger: trigger, isLocked: isLocked)
            // Note: Don't call syncState() here - it would read stale daemon state
            // and overwrite our optimistic local update. The polling timer handles sync.
        } catch {
            // Rollback optimistic update on IPC failure
            activeBlocks.removeAll { $0.blocklistId == blocklist.id }
            pendingOptimisticBlockIds.remove(blocklist.id)
            errorMessage = "Failed to activate blocklist: \(error.localizedDescription)"
        }
    }

    /// Deactivate a blocklist (will fail if locked)
    func deactivateBlocklist(_ blocklist: BlocklistConfig) {
        daemonManager?.refreshStatus()
        guard daemonHealth == .running else {
            errorMessage = "Cannot deactivate blocklist. \(daemonManager?.recoveryMessage ?? "Open Settings to set up the background helper. Existing blocks may still be active.")"
            return
        }

        // Check if there's a locked block - daemon will reject deactivation
        if let block = activeBlocks.first(where: { $0.blocklistId == blocklist.id }),
           block.isLocked && !block.isExpired {
            errorMessage = "Cannot deactivate: Block is locked until it expires"
            return
        }

        // OPTIMISTIC UPDATE: Remove block locally for instant UI feedback
        let removedBlock = activeBlocks.first { $0.blocklistId == blocklist.id }
        activeBlocks.removeAll { $0.blocklistId == blocklist.id }
        pendingOptimisticBlockIds.remove(blocklist.id)

        do {
            try ipcManager.deactivateBlocklist(blocklist.id)
            // Note: Don't call syncState() - polling timer handles sync
        } catch {
            // Rollback: restore the block on IPC failure
            if let block = removedBlock {
                activeBlocks.append(block)
            }
            errorMessage = "Failed to deactivate blocklist: \(error.localizedDescription)"
        }
    }

    // MARK: - Schedule Management

    /// Add a schedule trigger to a blocklist
    @discardableResult
    func addSchedule(to blocklist: BlocklistConfig, schedule: ScheduleBasedTrigger) -> UUID {
        let trigger = TriggerConfig.scheduleBased(schedule)
        guard canChangeConfiguration() else { return trigger.id }

        guard var updated = blocklists.first(where: { $0.id == blocklist.id }) else { return trigger.id }

        updated.triggers.append(trigger)
        updateBlocklist(updated)
        return trigger.id
    }

    /// Remove a schedule trigger from a blocklist
    func removeSchedule(triggerId: UUID, from blocklist: BlocklistConfig) {
        guard canChangeConfiguration() else { return }
        guard var updated = blocklists.first(where: { $0.id == blocklist.id }) else { return }
        updated.triggers.removeAll { $0.id == triggerId }
        updateBlocklist(updated)
    }

    /// Update an existing schedule trigger
    func updateSchedule(triggerId: UUID, in blocklist: BlocklistConfig, newSchedule: ScheduleBasedTrigger) {
        guard canChangeConfiguration() else { return }
        guard var updated = blocklists.first(where: { $0.id == blocklist.id }) else { return }

        // Find and update the trigger
        if let idx = updated.triggers.firstIndex(where: { $0.id == triggerId }) {
            // Preserve the trigger ID and enabled state
            let wasEnabled = updated.triggers[idx].isEnabled
            // Create new trigger with same ID
            let newTrigger = TriggerConfig(
                id: triggerId,
                type: .scheduleBased,
                scheduleBased: newSchedule,
                isEnabled: wasEnabled
            )
            updated.triggers[idx] = newTrigger
            updateBlocklist(updated)
        }
    }

    // MARK: - Independent Trigger Management

    /// Create a new independent trigger
    func createIndependentTrigger(_ trigger: IndependentTrigger) {
        guard canChangeConfiguration() else { return }
        // Update local state first
        independentTriggers.append(trigger)
        saveLocalState()

        // Try to sync to IPC (best effort)
        syncTriggersToIPC()

        // Reconfigure browser monitor with new patterns
        reconfigureBrowserMonitor()

        // Start browser monitoring if not already running
        if !isBrowserMonitoringActive && trigger.isEnabled {
            startBrowserMonitoring()
        }
    }

    /// Update an existing independent trigger
    func updateIndependentTrigger(_ trigger: IndependentTrigger) {
        guard canChangeConfiguration() else { return }
        guard let index = independentTriggers.firstIndex(where: { $0.id == trigger.id }) else { return }

        var updated = trigger
        updated.updatedAt = Date()

        // Update local state first
        independentTriggers[index] = updated
        saveLocalState()

        // Try to sync to IPC
        syncTriggersToIPC()

        // Reconfigure browser monitor with updated patterns
        reconfigureBrowserMonitor()
    }

    /// Delete an independent trigger
    func deleteIndependentTrigger(_ trigger: IndependentTrigger) {
        guard canChangeConfiguration() else { return }
        // Update local state first (optimistic update)
        independentTriggers.removeAll { $0.id == trigger.id }
        saveLocalState()

        // Try to sync to IPC
        do {
            try ipcManager.deleteIndependentTrigger(triggerId: trigger.id)
            // Note: Don't call syncState() here - it would read stale daemon state
        } catch {
            logger.error("IPC delete trigger failed: \(error.localizedDescription)")
        }

        // Reconfigure browser monitor
        reconfigureBrowserMonitor()

        // Stop browser monitoring if no more triggers
        if independentTriggers.isEmpty {
            stopBrowserMonitoring()
        }
    }

    /// Sync current independent triggers to IPC (best effort, doesn't fail UI)
    private func syncTriggersToIPC() {
        guard savedConfigurationDecoded else { return }
        do {
            try ipcManager.updateIndependentTriggers(independentTriggers)
            // Note: Don't call syncState() here - it would read stale daemon state
            // and overwrite our optimistic local update. The polling timer handles sync.
        } catch {
            // Log but don't show error to user - local state is saved
            logger.error("IPC trigger sync failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Daily Reset Time

    /// Update the global daily visit counter reset time
    func updateDailyResetTime(hour: Int, minute: Int) {
        guard canChangeConfiguration() else { return }
        dailyResetHour = hour
        dailyResetMinute = minute
        saveLocalState()

        do {
            try ipcManager.updateDailyResetTime(hour: hour, minute: minute)
        } catch {
            logger.error("IPC daily reset time sync failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Computed Properties

    /// Regular blocklists (block mode only)
    var regularBlocklists: [BlocklistConfig] {
        blocklists.filter { $0.mode == .block }
    }

    /// Allowlists (allow mode only)
    var allowLists: [BlocklistConfig] {
        blocklists.filter { $0.mode == .allow }
    }

    /// Whether any allow list is currently active
    var hasActiveAllowList: Bool {
        activeBlocks.contains { !$0.isExpired && $0.mode == .allow }
    }

    /// Total unique domains being allowed
    var totalDomainsAllowed: Int {
        Set(activeBlocks.filter { !$0.isExpired && $0.mode == .allow }.flatMap { $0.domains }).count
    }

    /// Get currently selected schedule (blocklist + trigger)
    var selectedSchedule: (blocklist: BlocklistConfig, trigger: TriggerConfig)? {
        guard let ids = selectedScheduleId,
              let blocklist = blocklists.first(where: { $0.id == ids.blocklistId }),
              let trigger = blocklist.triggers.first(where: { $0.id == ids.triggerId }) else {
            return nil
        }
        return (blocklist, trigger)
    }

    /// Get currently selected independent trigger
    var selectedTrigger: IndependentTrigger? {
        guard let id = selectedTriggerId else { return nil }
        return independentTriggers.first { $0.id == id }
    }

    /// Get active block for a blocklist
    func activeBlock(for blocklist: BlocklistConfig) -> ActiveBlock? {
        activeBlocks.first { $0.blocklistId == blocklist.id && !$0.isExpired }
    }

    /// Visit-count blocks caused by this trigger's domain or list actions.
    func activeBlocks(for trigger: IndependentTrigger) -> [ActiveBlock] {
        let ids = Set(trigger.urlPatterns.map { pattern -> UUID in
            switch pattern.blockAction {
            case .blockDomain: return pattern.id
            case .activateBlocklist(let blocklistId): return blocklistId
            }
        })
        return activeBlocks.filter {
            !$0.isExpired && $0.reason == .visitCountTrigger &&
                ($0.triggerId.map { $0 == trigger.id } ?? ids.contains($0.blocklistId))
        }
    }

    /// Check if blocklist is currently active
    func isBlocklistActive(_ blocklist: BlocklistConfig) -> Bool {
        activeBlock(for: blocklist) != nil
    }

    /// Check if blocklist has a locked block
    func isBlocklistLocked(_ blocklist: BlocklistConfig) -> Bool {
        guard let block = activeBlock(for: blocklist) else { return false }
        return block.isLocked
    }

    var liveBlocks: [ActiveBlock] {
        activeBlocks.filter { !$0.isExpired }
    }

    /// Total unique domains being blocked
    var totalDomainsBlocked: Int {
        Set(liveBlocks.filter { $0.mode == .block }.flatMap { $0.domains }).count
    }

    /// Get schedule triggers for a blocklist
    func scheduleTriggers(for blocklist: BlocklistConfig) -> [TriggerConfig] {
        blocklist.triggers.filter { $0.type == .scheduleBased }
    }

    /// All schedule triggers across all blocklists (both block and allow modes)
    var allScheduleTriggers: [(blocklist: BlocklistConfig, trigger: TriggerConfig)] {
        blocklists.flatMap { blocklist in
            scheduleTriggers(for: blocklist).map { (blocklist, $0) }
        }
    }

    /// Check if the app needs to keep running in background for browser monitoring
    /// Used by AppDelegate to show quit warning when visit-based triggers are active
    var requiresBackgroundMonitoring: Bool {
        independentTriggers.contains { $0.isEnabled }
    }

    // MARK: - Helpers

    /// Clear error message
    func clearError() {
        errorMessage = nil
    }
}

struct ConfigurationBackup: Codable {
    let blocklists: [BlocklistConfig]
    let triggers: [IndependentTrigger]
    let exportedAt: Date
}

private enum ConfigurationImportError: LocalizedError {
    case duplicateIDs
    case missingList

    var errorDescription: String? {
        switch self {
        case .duplicateIDs: return "The backup contains duplicate list or trigger IDs. Nothing was imported."
        case .missingList: return "A trigger refers to a list missing from the backup. Nothing was imported."
        }
    }
}
