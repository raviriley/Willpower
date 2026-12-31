import Foundation
import WillpowerKit
import WillpowerSync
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

    /// Trusted time minus the system clock. The daemon ends blocks by trusted time, so a changed clock must not mislead the app.
    private(set) var clockOffset: TimeInterval = 0
    var now: Date { Date().addingTimeInterval(clockOffset) }

    /// The waiting period in force, and the one the user asked for last.
    private(set) var commitmentDelay = 0
    private(set) var requestedCommitmentDelay = 0
    private(set) var isEmergencyUnlockEnabled = false
    private(set) var requestedEmergencyUnlock = false
    private(set) var emergencyUnlockWait = EmergencyUnlock.defaultWait
    private(set) var requestedEmergencyUnlockWait = EmergencyUnlock.defaultWait
    private(set) var allowlistsEnabled = false
    private(set) var pendingChanges: [PendingChange] = []
    private(set) var emergencyRequest: EmergencyRequest?
    private(set) var emergencyAvailability: EmergencyUnlock.Availability = .available

    let cloudSync: CloudSync
    var isSyncOn = false
    /// What the daemon wrote last.
    @ObservationIgnored var daemonState = WillpowerState()
    @ObservationIgnored var lastPushed: SyncSnapshot?
    @ObservationIgnored var lastSyncRefresh = ContinuousClock.now
    @ObservationIgnored var unprotectedSince: ContinuousClock.Instant?
    /// Settings and blocks from other devices need the daemon, so they apply again once it is back.
    @ObservationIgnored var missedRemoteChanges = false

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
    /// The list being set up in the new list sheet. Nothing is saved until the user confirms it.
    var newList: BlocklistConfig?
    var errorMessage: String?

    let ipcManager: IPCManager
    private let appEnforcer = AppEnforcer()
    private var syncTimer: Timer?
    private let browserMonitor: BrowserMonitor
    private var hasCheckedDaemonVersion = false
    private var heartbeatWasFresh = false
    private(set) var savedConfigurationDecoded = true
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
        let sentAt = ContinuousClock.now
        let isExtension: Bool
    }
    private var pendingBlocks: [UUID: PendingBlock] = [:]
    private struct RequestedSetting<Value: Equatable> {
        let value: Value
        let sentAt = ContinuousClock.now
    }
    private var sentCommitmentDelay: RequestedSetting<Int>?
    private var sentEmergencyUnlock: RequestedSetting<Bool>?
    private var sentEmergencyUnlockWait: RequestedSetting<Int>?
    private var sentAllowlistsEnabled: RequestedSetting<Bool>?
    /// Undone changes stay hidden until the daemon drops them.
    private var undoneChanges: [PendingChange] = []
    private var tabTargets: EnforcementTargets?
    private var returnTargets: EnforcementTargets?
    private var hasTabRules = false
    private var watchedPatterns: [URLPattern] = []
    private var isBrowserMonitoringActive = false
    private var adultDomains: Set<String>?
    private var previousDaemonBlocks: [ActiveBlock]?
    var notifyBlockChanges = false
    var notificationsDenied = false
    private let localNotificationsKey = "willpower.local.blockNotifications"
    /// The daemon drops commands older than 30 s, and its loop runs every 5 s.
    private static let optimisticBlockTimeout: Duration = .seconds(35)
    let defaults: UserDefaults

    init(ipcManager: IPCManager = IPCManager(role: .app), defaults: UserDefaults = .standard,
         cloudSync: CloudSync = CloudSync(storageURL: WillpowerViewModel.syncStorageURL)) {
        self.ipcManager = ipcManager
        self.defaults = defaults
        self.cloudSync = cloudSync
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
        isSyncOn = defaults.bool(forKey: Self.syncKey)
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

    func canChangeConfiguration() -> Bool {
        guard savedConfigurationDecoded else {
            errorMessage = "Willpower couldn't load your saved lists or triggers. They are unchanged on disk. Use Report a Bug in Settings to tell us."
            return false
        }
        return true
    }

    func saveLocalState() {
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
            if isSyncOn { startSync(isResuming: true) }

            syncTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncState()
                }
            }
        }
    }

    func stopStateSync() {
        syncTimer?.invalidate()
        syncTimer = nil
    }

    private func updateBrowserMonitor() {
        let patterns = patternsToWatch
        if patterns != watchedPatterns {
            watchedPatterns = patterns
            Task { await browserMonitor.setPatterns(patterns) }
        }
        let isNeeded = hasTabRules || !patterns.isEmpty
        guard isNeeded != isBrowserMonitoringActive else { return }
        isBrowserMonitoringActive = isNeeded
        Task {
            if isNeeded { await browserMonitor.startMonitoring() } else { await browserMonitor.stopMonitoring() }
        }
    }

    private var patternsToWatch: [URLPattern] {
        DaemonCore.patternsToWatch(desired: independentTriggers, enforced: daemonState.independentTriggers)
    }

    /// Hands running blocks to the parts of enforcement that need the user's session: browser tabs and open apps.
    private func enforceInSession() {
        let blocks = liveBlocks
        appEnforcer.update(blocks: blocks, now: now) { [weak self] block in
            self?.name(of: block) ?? "A block"
        }

        let page = Bundle.main.url(forResource: "blocked", withExtension: "html")
        returnTabs(from: page, running: blocks)
        updateTabRules(for: blocks, page: page)
        updateBrowserMonitor()
    }

    private func updateTabRules(for blocks: [ActiveBlock], page: URL?) {
        let targets = DaemonCore.enforcementTargets(for: WillpowerState(activeBlocks: blocks), now: now)
        guard targets != tabTargets else { return }
        tabTargets = targets
        let rules = tabRules(for: targets)
        Task { await browserMonitor.setTabRules(rules.isEmpty ? nil : rules, blockedPage: page) }
        hasTabRules = !rules.isEmpty
    }

    /// Sends tabs on the block page back once nothing blocks their website anymore.
    /// The daemon saves its state after it opens the websites. So a block it still lists counts here, even past its end.
    private func returnTabs(from page: URL?, running blocks: [ActiveBlock]) {
        let unfinished = daemonState.activeBlocks.map { block in
            var block = block
            block.expiresAt = nil
            return block
        }
        let targets = DaemonCore.enforcementTargets(for: WillpowerState(activeBlocks: blocks + unfinished), now: now)
        guard let page, targets != returnTargets else { return }
        returnTargets = targets
        let rules = tabRules(for: targets)
        Task { await browserMonitor.returnTabs(notCoveredBy: rules, blockedPage: page) }
    }

    private func tabRules(for targets: EnforcementTargets) -> TabRules {
        if targets.blocksAdultContent && adultDomains == nil { adultDomains = Set(AdultDomains.load()) }
        return TabRules(targets: targets, adultDomains: adultDomains ?? [])
    }

    func name(of block: ActiveBlock) -> String {
        blocklists.first { $0.id == block.blocklistId }?.name ?? daemonState.name(of: block)
            ?? (block.mode == .allow ? "An allowlist" : "A block")
    }

    /// Blocks that show as one can come from different lists, so their trigger names them.
    func name(of blocks: [ActiveBlock]) -> String {
        guard blocks.count > 1 else { return name(of: blocks[0]) }
        return daemonState.independentTriggers.first { $0.id == blocks[0].triggerId }?.name ?? "A trigger"
    }

    private func readRules(from state: WillpowerState) {
        daemonState = state
        // The daemon measures this every 5 s. Ignore noise so views do not refresh for nothing.
        if abs(state.clockOffset - clockOffset) > 1 { clockOffset = abs(state.clockOffset) > 1 ? state.clockOffset : 0 }

        undoneChanges.removeAll { !state.pendingChanges.contains($0) }
        let changes = state.pendingChanges.filter { !undoneChanges.contains($0) }.sorted { $0.appliesAt < $1.appliesAt }
        if changes != pendingChanges { pendingChanges = changes }

        if state.commitmentDelay != commitmentDelay { commitmentDelay = state.commitmentDelay }
        let requested = Commitment.requestedSettings(in: state)
        let wantedDelay = Self.latest(requested.commitmentDelay, sent: &sentCommitmentDelay)
        let wantsUnlock = Self.latest(requested.emergencyUnlockEnabled, sent: &sentEmergencyUnlock)
        let wantedUnlockWait = Self.latest(Commitment.requestedEmergencyUnlockWait(in: state), sent: &sentEmergencyUnlockWait)
        let wantsAllowlists = Self.latest(requested.allowlistsEnabled, sent: &sentAllowlistsEnabled)
        if wantedDelay != requestedCommitmentDelay { requestedCommitmentDelay = wantedDelay }
        if wantsUnlock != requestedEmergencyUnlock { requestedEmergencyUnlock = wantsUnlock }
        if wantedUnlockWait != requestedEmergencyUnlockWait { requestedEmergencyUnlockWait = wantedUnlockWait }
        if wantsAllowlists != allowlistsEnabled { allowlistsEnabled = wantsAllowlists }
        if state.emergencyUnlockEnabled != isEmergencyUnlockEnabled { isEmergencyUnlockEnabled = state.emergencyUnlockEnabled }
        if state.emergencyUnlockWait != emergencyUnlockWait { emergencyUnlockWait = state.emergencyUnlockWait }
        if state.emergencyRequest != emergencyRequest { emergencyRequest = state.emergencyRequest }
        let availability = EmergencyUnlock.availability(in: state, now: now)
        if availability != emergencyAvailability { emergencyAvailability = availability }
    }

    /// The value the app just sent, until the daemon has written it. Otherwise a switch would jump back for a moment.
    private static func latest<Value>(_ written: Value, sent: inout RequestedSetting<Value>?) -> Value {
        guard let request = sent, request.value != written, request.sentAt.duration(to: .now) < optimisticBlockTimeout else {
            sent = nil
            return written
        }
        return request.value
    }

    func setCommitmentDelay(_ seconds: Int) {
        guard sendCommand(.updateCommitmentDelay(seconds: seconds)) else { return }
        sentCommitmentDelay = RequestedSetting(value: seconds)
        requestedCommitmentDelay = seconds
    }

    func setEmergencyUnlockEnabled(_ isEnabled: Bool) {
        guard sendCommand(.setEmergencyUnlockEnabled(isEnabled: isEnabled)) else { return }
        sentEmergencyUnlock = RequestedSetting(value: isEnabled)
        requestedEmergencyUnlock = isEnabled
    }

    func setEmergencyUnlockWait(_ seconds: Int) {
        guard sendCommand(.setEmergencyUnlockWait(seconds: seconds)) else { return }
        sentEmergencyUnlockWait = RequestedSetting(value: seconds)
        requestedEmergencyUnlockWait = seconds
    }

    func setAllowlistsEnabled(_ isEnabled: Bool) {
        guard sendCommand(.setAllowlistsEnabled(isEnabled: isEnabled)) else { return }
        sentAllowlistsEnabled = RequestedSetting(value: isEnabled)
        allowlistsEnabled = isEnabled
    }

    func hidePendingChange(_ change: PendingChange) {
        undoneChanges.append(change)
        pendingChanges.removeAll { $0.id == change.id }
    }

    /// Only the daemon can change blocks, so a command needs it running.
    func sendCommand(_ command: DaemonCommand) -> Bool {
        daemonManager?.refreshStatus()
        guard daemonHealth == .running else {
            errorMessage = daemonManager?.recoveryMessage ?? "Open Settings to set up the background helper."
            return false
        }
        do {
            try ipcManager.queueCommand(command)
            return true
        } catch {
            errorMessage = "The background helper could not be reached: \(error.localizedDescription)"
            return false
        }
    }

    func syncState() {
        defer {
            enforceInSession()
            syncWithCloud()
        }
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

        if !isDaemonRunning, let state = try? ipcManager.loadState() {
            // Turning the helper off leaves its blocks in place, so keep showing and enforcing them.
            readRules(from: state)
            activeBlocks = state.activeBlocks.filter { $0.isRunning(at: now) }
        }

        if isDaemonRunning {
            let state = ipcManager.loadStateOrDefault()
            readRules(from: state)

            let now = self.now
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
                    BlockNotifier.shared.post(transition, name: name(of: block))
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
                } else if pending.sentAt.duration(to: .now) >= Self.optimisticBlockTimeout {
                    pendingBlocks[id] = nil
                    let name = blocklists.first(where: { $0.id == id })?.name ?? "the list"
                    errorMessage = pending.isExtension
                        ? "The background helper did not extend \(name). Try again."
                        : "The background helper did not start \(name). Try activating it again."
                }
            }

            var mergedBlocks = daemonBlocks.filter { pendingBlocks[$0.blocklistId] == nil }
            for id in pendingBlocks.keys {
                if let optimisticBlock = activeBlocks.first(where: { $0.blocklistId == id && $0.isRunning(at: now) }) {
                    mergedBlocks.append(optimisticBlock)
                }
            }

            if mergedBlocks != activeBlocks { activeBlocks = mergedBlocks }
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

    func startNewList(mode: BlocklistMode) {
        guard canChangeConfiguration() else { return }
        newList = BlocklistConfig(name: ListMode.forMode(mode).defaultName, domains: [], mode: mode)
    }

    func createList(_ list: BlocklistConfig) {
        guard canChangeConfiguration() else { return }
        blocklists.append(list)
        selectList(list.id, mode: list.mode)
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
                imported.keywords = KeywordParser.keywords(in: list.keywords.joined(separator: ","), existing: [])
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

    func saveList(_ draft: EditDraft<BlocklistConfig>) {
        guard draft.hasChanges, let current = blocklists.first(where: { $0.id == draft.original.id }) else { return }
        updateBlocklist(draft.applied(to: current))
    }

    func deleteBlocklist(_ blocklist: BlocklistConfig) {
        guard canChangeConfiguration() else { return }
        if isBlocklistLocked(blocklist) {
            errorMessage = "Cannot delete blocklist with active locked block"
            return
        }

        blocklists.removeAll { $0.id == blocklist.id }
        if selectedBlocklistId == blocklist.id { selectedBlocklistId = nil }
        if selectedAllowlistId == blocklist.id { selectedAllowlistId = nil }
        saveLocalState()

        syncBlocklistsToIPC()
    }

    func syncBlocklistsToIPC() {
        guard savedConfigurationDecoded else { return }
        do {
            try ipcManager.updateBlocklists(blocklists)
        } catch {
            logger.error("IPC sync failed: \(error.localizedDescription)")
        }
    }

    func activateBlocklist(_ blocklist: BlocklistConfig, durationSeconds: Int, isLocked: Bool = true, isLocalOnly: Bool = false) {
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
            startedAt: now,
            expiresAt: now.addingTimeInterval(TimeInterval(durationSeconds)),
            isLocked: isLocked,
            isLocalOnly: isLocalOnly
        )

        activeBlocks.removeAll { $0.blocklistId == blocklist.id }
        activeBlocks.append(optimisticBlock)

        // The daemon times the block by its own trusted clock, which may be corrected by a few seconds meanwhile.
        let expectedEnd = optimisticBlock.expiresAt!.addingTimeInterval(-30)
        pendingBlocks[blocklist.id] = PendingBlock(expectedEnd: expectedEnd, isExtension: false)

        do {
            try ipcManager.activateBlocklist(blocklist.id, trigger: trigger, isLocked: isLocked, isLocalOnly: isLocalOnly)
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
              let index = activeBlocks.firstIndex(where: { $0.blocklistId == list.id && $0.isRunning(at: now) }),
              let expiresAt = activeBlocks[index].expiresAt else { return }

        // IPC's ISO 8601 dates lose fractional seconds.
        let until = Date(timeIntervalSince1970: floor(expiresAt.addingTimeInterval(TimeInterval(seconds)).timeIntervalSince1970))
        activeBlocks[index].expiresAt = until
        pendingBlocks[list.id] = PendingBlock(expectedEnd: until, isExtension: true)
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

        if isBlocklistLocked(blocklist) {
            errorMessage = "Cannot deactivate: Block is locked until it expires"
            return
        }

        let removedBlock = activeBlocks.first { $0.blocklistId == blocklist.id }
        activeBlocks.removeAll { $0.blocklistId == blocklist.id }
        pendingBlocks[blocklist.id] = nil

        do {
            try ipcManager.deactivateBlocklist(blocklist.id)
            if let removedBlock { recordEndedBlock(removedBlock) }
        } catch {
            if let block = removedBlock {
                activeBlocks.append(block)
            }
            errorMessage = "Failed to deactivate blocklist: \(error.localizedDescription)"
        }
    }

    func lockEnd(saving schedule: ScheduleDraft, in listId: UUID) -> Date? {
        blocklists.first { $0.id == listId }.flatMap { daemonState.lockEnd(saving: schedule, in: $0, now: now) }
    }

    func lockedEdit(saving list: BlocklistConfig) -> LockedEdit? {
        // The daemon needs a few seconds to write a block that just started or ended.
        var state = daemonState
        state.activeBlocks = activeBlocks
        return state.lockedEdit(saving: list, now: now)
    }

    func saveSchedule(_ schedule: ScheduleDraft, in listId: UUID) {
        guard canChangeConfiguration() else { return }
        guard var updated = blocklists.first(where: { $0.id == listId }) else { return }
        updated.save(schedule)
        updateBlocklist(updated)
    }

    func removeSchedule(triggerId: UUID, from blocklist: BlocklistConfig) {
        guard canChangeConfiguration() else { return }
        guard var updated = blocklists.first(where: { $0.id == blocklist.id }) else { return }
        updated.triggers.removeAll { $0.id == triggerId }
        updateBlocklist(updated)
    }

    func createIndependentTrigger(_ trigger: IndependentTrigger) {
        guard canChangeConfiguration() else { return }
        independentTriggers.append(trigger)
        saveLocalState()

        syncTriggersToIPC()
    }

    func updateIndependentTrigger(_ trigger: IndependentTrigger) {
        guard canChangeConfiguration() else { return }
        guard let index = independentTriggers.firstIndex(where: { $0.id == trigger.id }) else { return }

        var updated = trigger
        updated.updatedAt = Date()

        independentTriggers[index] = updated
        saveLocalState()

        syncTriggersToIPC()
    }

    func saveTrigger(_ draft: EditDraft<IndependentTrigger>) {
        guard draft.hasChanges, let current = independentTriggers.first(where: { $0.id == draft.original.id }) else { return }
        updateIndependentTrigger(draft.applied(to: current))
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
    }

    func syncTriggersToIPC() {
        guard savedConfigurationDecoded else { return }
        updateBrowserMonitor()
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
        DaemonCore.enforcementTargets(for: WillpowerState(activeBlocks: liveBlocks), now: now).allowedDomains.count
    }

    func openSites(of block: ActiveBlock) -> [String] {
        DaemonCore.openSites(of: block, running: liveBlocks, now: now)
    }

    func closedSiteCount(starting list: BlocklistConfig) -> Int {
        DaemonCore.closedSiteCount(starting: list, running: liveBlocks, now: now)
    }

    /// An allowlist block blocks everything it does not allow, so its count is the one that matters.
    var blockingSummary: String {
        if hasActiveAllowList { return "Allowing only \(counted(totalDomainsAllowed, "website"))" }
        let blocks = liveBlocks.filter { $0.mode == .block }
        return "Blocking " + describeContent(
            domains: totalDomainsBlocked,
            apps: totalAppsBlocked,
            keywords: Set(blocks.flatMap(\.keywords)).count,
            blocksAdultContent: blocks.contains(where: \.blocksAdultContent)
        )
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
        activeBlocks.first { $0.blocklistId == blocklist.id && $0.isRunning(at: now) }
    }

    func activeBlocks(for trigger: IndependentTrigger) -> [ActiveBlock] {
        let ids = Set(trigger.urlPatterns.map { pattern -> UUID in
            switch pattern.blockAction {
            case .blockDomain: return pattern.id
            case .activateBlocklist(let blocklistId): return blocklistId
            }
        })
        return activeBlocks.filter {
            $0.isRunning(at: now) && $0.reason == .visitCountTrigger &&
                ($0.triggerId.map { $0 == trigger.id } ?? ids.contains($0.blocklistId))
        }
    }

    func visitCount(of trigger: IndependentTrigger) -> Int {
        trigger.visits(in: visitRecords)
    }

    func visitsStartingBlock(saving trigger: IndependentTrigger) -> Int? {
        var state = daemonState
        state.visitRecords = visitRecords
        return state.visitsStartingBlock(saving: trigger)
    }

    func isBlocklistActive(_ blocklist: BlocklistConfig) -> Bool {
        activeBlock(for: blocklist) != nil
    }

    func isBlocklistLocked(_ blocklist: BlocklistConfig) -> Bool {
        guard let block = activeBlock(for: blocklist) else { return false }
        return block.isLocked
    }

    var liveBlocks: [ActiveBlock] {
        activeBlocks.filter { $0.isRunning(at: now) }
    }

    var totalDomainsBlocked: Int {
        Set(liveBlocks.filter { $0.mode == .block }.flatMap { $0.domains }).count
    }

    var totalAppsBlocked: Int {
        Set(liveBlocks.flatMap(\.apps).map(\.bundleIdentifier)).count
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
        !patternsToWatch.isEmpty || liveBlocks.contains { !$0.keywords.isEmpty }
    }

    /// The daemon opens the app again when a running block depends on it.
    var reopensAfterQuit: Bool { DaemonCore.needsApp(daemonState, now: now) }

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
