import Foundation
import WillpowerKit
import WillpowerSync

/// Copies lists, triggers, settings, and blocks between this Mac and the user's other devices.
extension WillpowerViewModel {
    static let syncKey = "willpower.local.sync"
    private static let deviceIDKey = "willpower.local.deviceID"
    private static let protectionAlertsKey = "willpower.local.protectionAlerts"
    /// CloudKit pushes changes on its own when it can. This covers the times it cannot.
    /// Counted by `ContinuousClock`: with the system clock, setting it back an hour would stop the refresh for an hour.
    private static let refreshInterval: Duration = .seconds(120)
    /// Updating the helper stops it for a moment, which should not alarm the other devices.
    private static let unprotectedGrace: Duration = .seconds(120)

    nonisolated static var syncStorageURL: URL {
        URL.applicationSupportDirectory.appending(path: "Willpower/sync.json")
    }

    var otherDevices: [SyncedDevice] {
        cloudSync.devices.others(than: deviceID, now: now)
    }

    private var deviceID: UUID {
        if let id = defaults.string(forKey: Self.deviceIDKey).flatMap(UUID.init(uuidString:)) { return id }
        let id = UUID()
        defaults.set(id.uuidString, forKey: Self.deviceIDKey)
        return id
    }

    func setSync(_ isOn: Bool) {
        guard isOn != isSyncOn else { return }
        isSyncOn = isOn
        defaults.set(isOn, forKey: Self.syncKey)
        if isOn {
            startSync(isResuming: false)
            // For the warning that blocking was switched off on another device.
            Task { await BlockNotifier.shared.requestAuthorization() }
        } else {
            cloudSync.stop()
            lastPushed = nil
        }
    }

    func startSync(isResuming: Bool) {
        // An unreadable list must not look like a deleted one to the other devices.
        guard savedConfigurationDecoded else { return }
        cloudSync.onRemoteChange = { [weak self] snapshot, ended in self?.apply(snapshot, ended: ended) }
        cloudSync.onWillMerge = { [weak self] in self?.pushLocalChanges() }
        let snapshot = localSnapshot()
        lastPushed = snapshot
        lastSyncRefresh = .now
        cloudSync.start(with: snapshot, isResuming: isResuming, now: now)
    }

    /// Runs with every state sync. Pushes only when something here changed.
    func syncWithCloud() {
        unprotectedSince = isDaemonRunning ? nil : unprotectedSince ?? .now
        guard cloudSync.isOn, savedConfigurationDecoded else { return }
        if !isDaemonRunning {
            missedRemoteChanges = true
        } else if missedRemoteChanges {
            missedRemoteChanges = false
            cloudSync.replay()
        }
        warnAboutUnprotectedDevices()
        pushLocalChanges()
        if lastSyncRefresh.duration(to: .now) > Self.refreshInterval {
            lastSyncRefresh = .now
            Task { await cloudSync.refresh() }
        }
    }

    private func pushLocalChanges() {
        let snapshot = localSnapshot()
        guard snapshot != lastPushed else { return }
        lastPushed = snapshot
        cloudSync.push(snapshot, now: now)
    }

    private func warnAboutUnprotectedDevices() {
        let saved = defaults.data(forKey: Self.protectionAlertsKey).flatMap { try? JSONDecoder().decode(ProtectionAlerts.self, from: $0) }
        var alerts = saved ?? ProtectionAlerts()
        let devices = alerts.due(for: otherDevices, now: now)
        guard alerts != saved, let data = try? JSONEncoder().encode(alerts) else { return }
        defaults.set(data, forKey: Self.protectionAlertsKey)
        devices.forEach(BlockNotifier.shared.postBlockingIsOff)
    }

    func recordEndedBlock(_ block: ActiveBlock) {
        guard cloudSync.isOn else { return }
        cloudSync.push(localSnapshot(excluding: block.id), ended: [block.id], now: now)
    }

    private func localSnapshot(excluding endedBlock: UUID? = nil) -> SyncSnapshot {
        let hour = floor(now.timeIntervalSince1970 / 3_600) * 3_600
        let isProtected = unprotectedSince.map { $0.duration(to: .now) < Self.unprotectedGrace } ?? true
        return SyncSnapshot(
            lists: blocklists,
            triggers: independentTriggers,
            blocks: SyncSnapshot.shareable(daemonState.activeBlocks.filter { $0.isRunning(at: now) && $0.id != endedBlock }),
            unlocks: daemonState.releases,
            // Without the daemon, settings from other devices have not taken effect here, so these may be old.
            settings: isDaemonRunning ? SyncedSettings(
                dailyResetHour: dailyResetHour, dailyResetMinute: dailyResetMinute,
                commitmentDelay: requestedCommitmentDelay, emergencyUnlockEnabled: requestedEmergencyUnlock,
                emergencyUnlockWait: requestedEmergencyUnlockWait, allowlistsEnabled: allowlistsEnabled
            ) : nil,
            devices: [SyncedDevice(id: deviceID, name: Host.current().localizedName ?? "Mac", kind: .mac,
                                   lastSeen: Date(timeIntervalSince1970: hour), isProtected: isProtected)]
        )
    }

    private func apply(_ remote: SyncSnapshot, ended: Set<UUID>) {
        guard canChangeConfiguration() else { return }
        // The same order as `SyncSnapshot.commands`.
        if let settings = remote.settings {
            if (settings.dailyResetHour, settings.dailyResetMinute) != (dailyResetHour, dailyResetMinute) {
                updateDailyResetTime(hour: settings.dailyResetHour, minute: settings.dailyResetMinute)
            }
            if isDaemonRunning {
                if settings.commitmentDelay != requestedCommitmentDelay { setCommitmentDelay(settings.commitmentDelay) }
                if let wait = settings.emergencyUnlockWait, wait != requestedEmergencyUnlockWait { setEmergencyUnlockWait(wait) }
                if settings.emergencyUnlockEnabled != requestedEmergencyUnlock { setEmergencyUnlockEnabled(settings.emergencyUnlockEnabled) }
                if settings.allowlistsEnabled != allowlistsEnabled { setAllowlistsEnabled(settings.allowlistsEnabled) }
            }
        }
        let lists = remote.lists(replacing: blocklists)
        if lists != blocklists {
            blocklists = lists
            saveLocalState()
            syncBlocklistsToIPC()
        }
        let triggers = remote.triggers(replacing: independentTriggers)
        if triggers != independentTriggers {
            independentTriggers = triggers
            saveLocalState()
            syncTriggersToIPC()
        }
        guard isDaemonRunning else { return }
        for command in remote.blockCommands(for: daemonState, ended: ended, now: now) { _ = sendCommand(command) }
    }
}
