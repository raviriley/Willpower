import Foundation
import WillpowerKit
import AppKit
import os.log

private nonisolated let logger = WillpowerLogger.viewModel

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


@MainActor
@Observable
final class WillpowerViewModel {

    var blocklists: [BlocklistConfig] = []

    var independentTriggers: [IndependentTrigger] = []

    var activeBlocks: [ActiveBlock] = []

    var visitRecords: [VisitRecord] = []

    var dailyResetHour: Int = 5
    var dailyResetMinute: Int = 0

    var daemonHealth: DaemonHealth { daemonManager?.health ?? .notInstalled }
    var isDaemonRunning: Bool { daemonHealth == .running }
    var lastDaemonHeartbeat: Date?
    var daemonVersion: String?

    var isBrowserMonitoringActive: Bool = false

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

    private let ipcManager: IPCManager
    private var syncTimer: Timer?
    private let browserMonitor: BrowserMonitor
    private var hasCheckedDaemonVersion = false
    private var heartbeatWasFresh = false
    private var savedConfigurationDecoded = true
    private var blocklistsDecoded = true
    private var triggersDecoded = true

    var daemonManager: DaemonManager?

    private let localBlocklistsKey = "willpower.local.blocklists"
    private let localTriggersKey = "willpower.local.triggers"

    private var hasSavedConfiguration: Bool {
        defaults.data(forKey: localBlocklistsKey) != nil || defaults.data(forKey: localTriggersKey) != nil
    }
    private let localDailyResetHourKey = "willpower.local.dailyResetHour"
    private let localDailyResetMinuteKey = "willpower.local.dailyResetMinute"

    private struct PendingBlock {
        let expectedEnd: Date
        let sentAt: Date
        let isExtension: Bool
    }
    private var pendingBlocks: [UUID: PendingBlock] = [:]
    private var previousDaemonBlocks: [ActiveBlock]?
    var notifyBlockChanges = false
    var notificationsDenied = false
    private let localNotificationsKey = "willpower.local.blockNotifications"
    /// The daemon drops commands older than 30 s, and its loop runs every 5 s.
    private static let optimisticBlockTimeout: TimeInterval = 35
    private let defaults: UserDefaults

    init(ipcManager: IPCManager = IPCManager(role: .app), defaults: UserDefaults = .standard) {
        self.ipcManager = ipcManager
        self.defaults = defaults
        self.browserMonitor = BrowserMonitor()
        _ = BlockNotifier.shared

        loadLocalState()

        Task {
            await setupBrowserMonitorCallback()
        }
    }

    private func setupBrowserMonitorCallback() async {
        await browserMonitor.setOnPatternMatch { [weak self] pattern in
            guard let self else { return }
            do {
                try self.ipcManager.reportVisit(patternId: pattern.id, url: pattern.pattern)
                logger.debug("Reported visit for pattern: \(pattern.pattern)")
            } catch {
                logger.error("Failed to report visit: \(error.localizedDescription)")
            }
        }
    }

    private func loadLocalState() {
        notifyBlockChanges = defaults.bool(forKey: localNotificationsKey)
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

    func setNotifyBlockChanges(_ enabled: Bool) {
        notifyBlockChanges = enabled
        if enabled {
            Task {
                await BlockNotifier.shared.requestAuthorization()
                guard notifyBlockChanges else { return }
                defaults.set(true, forKey: localNotificationsKey)
                await refreshNotificationPermission()
            }
        } else {
            defaults.set(false, forKey: localNotificationsKey)
            notificationsDenied = false
        }
    }

    func refreshNotificationPermission() async {
        let denied = await BlockNotifier.shared.isDenied()
        notificationsDenied = notifyBlockChanges && denied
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

    nonisolated func startStateSync() {
        Task { @MainActor in
            guard syncTimer == nil else { return }

            syncState()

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

    private var hasVisitCountTriggers: Bool {
        independentTriggers.contains { $0.isEnabled }
    }

    func stopStateSync() {
        syncTimer?.invalidate()
        syncTimer = nil
    }

    func startBrowserMonitoring() {
        Task {
            await configureBrowserMonitorPatterns()

            await browserMonitor.startMonitoring()
            isBrowserMonitoringActive = await browserMonitor.isActive()
            logger.info("Browser monitoring started")
        }
    }

    func stopBrowserMonitoring() {
        Task {
            await browserMonitor.stopMonitoring()
            isBrowserMonitoringActive = false
            logger.info("Browser monitoring stopped")
        }
    }

    private func configureBrowserMonitorPatterns() async {
        var patterns: [URLPattern] = []

        for trigger in independentTriggers where trigger.isEnabled {
            patterns.append(contentsOf: trigger.urlPatterns)
        }

        await browserMonitor.setPatterns(patterns)
        logger.debug("Configured browser monitor with \(patterns.count) pattern(s)")
    }

    func reconfigureBrowserMonitor() {
        guard isBrowserMonitoringActive else { return }
        Task {
            await configureBrowserMonitorPatterns()
        }
    }

    func syncState() {
        daemonManager?.refreshStatus()
        lastDaemonHeartbeat = ipcManager.lastDaemonHeartbeat()
        let heartbeatIsFresh = ipcManager.isDaemonAlive()
        if !heartbeatIsFresh {
            heartbeatWasFresh = false
        } else if !heartbeatWasFresh {
            if !savedConfigurationDecoded {
                logger.error("Skipping daemon configuration resend because saved configuration could not be decoded")
                heartbeatWasFresh = true
            } else {
                do {
                    if hasSavedConfiguration {
                        try ipcManager.updateBlocklists(blocklists)
                        try ipcManager.updateIndependentTriggers(independentTriggers)
                    }
                    if hasSavedConfiguration || defaults.object(forKey: localDailyResetHourKey) != nil {
                        try ipcManager.updateDailyResetTime(hour: dailyResetHour, minute: dailyResetMinute)
                    }
                    heartbeatWasFresh = true
                } catch {
                    logger.error("Could not resend configuration after daemon reconnect: \(error.localizedDescription)")
                }
            }
        }

        if isDaemonRunning {
            let state = ipcManager.loadStateOrDefault()

            let now = Date()
            let daemonBlocks = state.activeBlocks.filter { !$0.isExpired(at: now) }
            if notifyBlockChanges {
                for transition in BlockTransitions.changes(from: previousDaemonBlocks, to: state.activeBlocks, now: now) {
                    let block: ActiveBlock
                    switch transition {
                    case .started(let value): block = value
                    case .ended(let value):
                        guard pendingBlocks[value.blocklistId]?.isExtension != true else { continue }
                        block = value
                    }
                    let name: String
                    if block.reason == .visitCountTrigger,
                       let triggerId = block.triggerId,
                       let trigger = independentTriggers.first(where: { $0.id == triggerId }),
                       !blocklists.contains(where: { $0.id == block.blocklistId }) {
                        name = trigger.name
                    } else {
                        name = blocklists.first(where: { $0.id == block.blocklistId })?.name
                            ?? (block.mode == .allow ? "An allowlist" : "A block")
                    }
                    BlockNotifier.shared.post(transition, name: name)
                }
            }
            let retainedExtensions = (previousDaemonBlocks ?? []).filter { block in
                block.isExpired(at: now) && pendingBlocks[block.blocklistId]?.isExtension == true &&
                    !daemonBlocks.contains(where: { $0.id == block.id })
            }
            previousDaemonBlocks = daemonBlocks + retainedExtensions
            for (id, pending) in pendingBlocks {
                if daemonBlocks.contains(where: { $0.blocklistId == id && ($0.expiresAt.map { $0 >= pending.expectedEnd } ?? false) }) {
                    pendingBlocks[id] = nil
                } else if now.timeIntervalSince(pending.sentAt) >= Self.optimisticBlockTimeout {
                    pendingBlocks[id] = nil
                    let name = blocklists.first(where: { $0.id == id })?.name ?? "the list"
                    errorMessage = pending.isExtension
                        ? "The background helper did not extend \(name). Try again."
                        : "The background helper did not start \(name). Try activating it again."
                }
            }

            var mergedBlocks = daemonBlocks.filter { pendingBlocks[$0.blocklistId] == nil }
            for id in pendingBlocks.keys {
                if let optimisticBlock = activeBlocks.first(where: { $0.blocklistId == id && !$0.isExpired }) {
                    mergedBlocks.append(optimisticBlock)
                }
            }

            activeBlocks = mergedBlocks
            visitRecords = state.visitRecords
            daemonVersion = state.daemonVersion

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

    func createBlocklist(name: String, domains: [String]) {
        guard canChangeConfiguration() else { return }
        let cleanedDomains = domains.compactMap { DomainParser.legacyDomain($0) }
        let newBlocklist = BlocklistConfig(name: name, domains: cleanedDomains)

        blocklists.append(newBlocklist)
        selectedBlocklistId = newBlocklist.id
        saveLocalState()

        syncBlocklistsToIPC()
    }

    func createAllowlist(name: String, domains: [String]) {
        guard canChangeConfiguration() else { return }
        let cleanedDomains = domains.compactMap { DomainParser.legacyDomain($0) }
        let newAllowlist = BlocklistConfig(name: name, domains: cleanedDomains, mode: .allow)

        blocklists.append(newAllowlist)
        selectedAllowlistId = newAllowlist.id
        saveLocalState()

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

    func updateBlocklist(_ blocklist: BlocklistConfig) {
        guard canChangeConfiguration() else { return }
        guard let index = blocklists.firstIndex(where: { $0.id == blocklist.id }) else { return }

        var updated = blocklist
        updated.updatedAt = Date()

        blocklists[index] = updated
        saveLocalState()

        syncBlocklistsToIPC()
    }

    func deleteBlocklist(_ blocklist: BlocklistConfig) {
        guard canChangeConfiguration() else { return }
        if let activeBlock = activeBlocks.first(where: { $0.blocklistId == blocklist.id }),
           activeBlock.isLocked && !activeBlock.isExpired {
            errorMessage = "Cannot delete blocklist with active locked block"
            return
        }

        blocklists.removeAll { $0.id == blocklist.id }
        if selectedBlocklistId == blocklist.id { selectedBlocklistId = nil }
        if selectedAllowlistId == blocklist.id { selectedAllowlistId = nil }
        saveLocalState()

        syncBlocklistsToIPC()
    }

    private func syncBlocklistsToIPC() {
        guard savedConfigurationDecoded else { return }
        do {
            try ipcManager.updateBlocklists(blocklists)
            reconfigureBrowserMonitor()
        } catch {
            logger.error("IPC sync failed: \(error.localizedDescription)")
        }
    }

    func activateBlocklist(_ blocklist: BlocklistConfig, durationSeconds: Int, isLocked: Bool = true) {
        daemonManager?.refreshStatus()
        guard daemonHealth == .running else {
            errorMessage = "Cannot activate blocklist. \(daemonManager?.recoveryMessage ?? "Open Settings to set up the background helper.")"
            return
        }

        let trigger = TriggerConfig.timeBased(
            TimeBasedTrigger(durationSeconds: durationSeconds)
        )

        let optimisticBlock = ActiveBlock(
            list: blocklist,
            reason: .timeBasedTrigger,
            startedAt: Date(),
            expiresAt: Date().addingTimeInterval(TimeInterval(durationSeconds)),
            isLocked: isLocked
        )

        activeBlocks.removeAll { $0.blocklistId == blocklist.id }
        activeBlocks.append(optimisticBlock)

        // IPC's ISO 8601 dates lose fractional seconds.
        let expectedEnd = Date(timeIntervalSince1970: floor(optimisticBlock.expiresAt!.timeIntervalSince1970))
        pendingBlocks[blocklist.id] = PendingBlock(expectedEnd: expectedEnd, sentAt: Date(), isExtension: false)

        do {
            try ipcManager.activateBlocklist(blocklist.id, trigger: trigger, isLocked: isLocked)
        } catch {
            activeBlocks.removeAll { $0.blocklistId == blocklist.id }
            pendingBlocks[blocklist.id] = nil
            errorMessage = "Failed to activate blocklist: \(error.localizedDescription)"
        }
    }

    func extendBlock(_ list: BlocklistConfig, bySeconds seconds: Int) {
        daemonManager?.refreshStatus()
        guard daemonHealth == .running else {
            errorMessage = "Cannot extend block. \(daemonManager?.recoveryMessage ?? "Open Settings to set up the background helper.")"
            return
        }
        guard seconds > 0,
              let index = activeBlocks.firstIndex(where: { $0.blocklistId == list.id && !$0.isExpired }),
              let expiresAt = activeBlocks[index].expiresAt else { return }

        let until = Date(timeIntervalSince1970: floor(expiresAt.addingTimeInterval(TimeInterval(seconds)).timeIntervalSince1970))
        activeBlocks[index].expiresAt = until
        pendingBlocks[list.id] = PendingBlock(expectedEnd: until, sentAt: Date(), isExtension: true)
        do {
            try ipcManager.extendBlock(list.id, until: until)
        } catch {
            activeBlocks[index].expiresAt = expiresAt
            pendingBlocks[list.id] = nil
            errorMessage = "Failed to extend block: \(error.localizedDescription)"
        }
    }

    func deactivateBlocklist(_ blocklist: BlocklistConfig) {
        daemonManager?.refreshStatus()
        guard daemonHealth == .running else {
            errorMessage = "Cannot deactivate blocklist. \(daemonManager?.recoveryMessage ?? "Open Settings to set up the background helper. Existing blocks may still be active.")"
            return
        }

        if let block = activeBlocks.first(where: { $0.blocklistId == blocklist.id }),
           block.isLocked && !block.isExpired {
            errorMessage = "Cannot deactivate: Block is locked until it expires"
            return
        }

        let removedBlock = activeBlocks.first { $0.blocklistId == blocklist.id }
        activeBlocks.removeAll { $0.blocklistId == blocklist.id }
        pendingBlocks[blocklist.id] = nil

        do {
            try ipcManager.deactivateBlocklist(blocklist.id)
        } catch {
            if let block = removedBlock {
                activeBlocks.append(block)
            }
            errorMessage = "Failed to deactivate blocklist: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func addSchedule(to blocklist: BlocklistConfig, schedule: ScheduleBasedTrigger) -> UUID {
        let trigger = TriggerConfig.scheduleBased(schedule)
        guard canChangeConfiguration() else { return trigger.id }

        guard var updated = blocklists.first(where: { $0.id == blocklist.id }) else { return trigger.id }

        updated.triggers.append(trigger)
        updateBlocklist(updated)
        return trigger.id
    }

    func removeSchedule(triggerId: UUID, from blocklist: BlocklistConfig) {
        guard canChangeConfiguration() else { return }
        guard var updated = blocklists.first(where: { $0.id == blocklist.id }) else { return }
        updated.triggers.removeAll { $0.id == triggerId }
        updateBlocklist(updated)
    }

    func updateSchedule(triggerId: UUID, in blocklist: BlocklistConfig, newSchedule: ScheduleBasedTrigger) {
        guard canChangeConfiguration() else { return }
        guard var updated = blocklists.first(where: { $0.id == blocklist.id }) else { return }

        if let idx = updated.triggers.firstIndex(where: { $0.id == triggerId }) {
            let wasEnabled = updated.triggers[idx].isEnabled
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

    func createIndependentTrigger(_ trigger: IndependentTrigger) {
        guard canChangeConfiguration() else { return }
        independentTriggers.append(trigger)
        saveLocalState()

        syncTriggersToIPC()

        reconfigureBrowserMonitor()

        if !isBrowserMonitoringActive && trigger.isEnabled {
            startBrowserMonitoring()
        }
    }

    func updateIndependentTrigger(_ trigger: IndependentTrigger) {
        guard canChangeConfiguration() else { return }
        guard let index = independentTriggers.firstIndex(where: { $0.id == trigger.id }) else { return }

        var updated = trigger
        updated.updatedAt = Date()

        independentTriggers[index] = updated
        saveLocalState()

        syncTriggersToIPC()

        reconfigureBrowserMonitor()
    }

    func deleteIndependentTrigger(_ trigger: IndependentTrigger) {
        guard canChangeConfiguration() else { return }
        independentTriggers.removeAll { $0.id == trigger.id }
        saveLocalState()

        do {
            try ipcManager.deleteIndependentTrigger(triggerId: trigger.id)
        } catch {
            logger.error("IPC delete trigger failed: \(error.localizedDescription)")
        }

        reconfigureBrowserMonitor()

        if independentTriggers.isEmpty {
            stopBrowserMonitoring()
        }
    }

    private func syncTriggersToIPC() {
        guard savedConfigurationDecoded else { return }
        do {
            try ipcManager.updateIndependentTriggers(independentTriggers)
        } catch {
            logger.error("IPC trigger sync failed: \(error.localizedDescription)")
        }
    }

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

    var regularBlocklists: [BlocklistConfig] {
        blocklists.filter { $0.mode == .block }
    }

    var allowLists: [BlocklistConfig] {
        blocklists.filter { $0.mode == .allow }
    }

    var hasActiveAllowList: Bool {
        liveBlocks.contains { $0.mode == .allow }
    }

    var totalDomainsAllowed: Int {
        Set(liveBlocks.filter { $0.mode == .allow }.flatMap { $0.domains }).count
    }

    /// An allowlist block blocks everything it does not allow, so its count is the one that matters.
    var blockingSummary: String {
        let (verb, count) = hasActiveAllowList ? ("Allowing only", totalDomainsAllowed) : ("Blocking", totalDomainsBlocked)
        return "\(verb) \(count) domain\(count == 1 ? "" : "s")"
    }

    var selectedSchedule: (blocklist: BlocklistConfig, trigger: TriggerConfig)? {
        guard let ids = selectedScheduleId,
              let blocklist = blocklists.first(where: { $0.id == ids.blocklistId }),
              let trigger = blocklist.triggers.first(where: { $0.id == ids.triggerId }) else {
            return nil
        }
        return (blocklist, trigger)
    }

    var selectedTrigger: IndependentTrigger? {
        guard let id = selectedTriggerId else { return nil }
        return independentTriggers.first { $0.id == id }
    }

    func activeBlock(for blocklist: BlocklistConfig) -> ActiveBlock? {
        activeBlocks.first { $0.blocklistId == blocklist.id && !$0.isExpired }
    }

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

    func isBlocklistActive(_ blocklist: BlocklistConfig) -> Bool {
        activeBlock(for: blocklist) != nil
    }

    func isBlocklistLocked(_ blocklist: BlocklistConfig) -> Bool {
        guard let block = activeBlock(for: blocklist) else { return false }
        return block.isLocked
    }

    var liveBlocks: [ActiveBlock] {
        activeBlocks.filter { !$0.isExpired }
    }

    var totalDomainsBlocked: Int {
        Set(liveBlocks.filter { $0.mode == .block }.flatMap { $0.domains }).count
    }

    func scheduleTriggers(for blocklist: BlocklistConfig) -> [TriggerConfig] {
        blocklist.triggers.filter { $0.type == .scheduleBased }
    }

    var allScheduleTriggers: [(blocklist: BlocklistConfig, trigger: TriggerConfig)] {
        blocklists.flatMap { blocklist in
            scheduleTriggers(for: blocklist).map { (blocklist, $0) }
        }
    }

    var requiresBackgroundMonitoring: Bool {
        independentTriggers.contains { $0.isEnabled }
    }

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
