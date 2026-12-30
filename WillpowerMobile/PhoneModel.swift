import Combine
import FamilyControls
import Foundation
import UIKit
import WillpowerKit
import WillpowerSync

/// The iPhone app's state. Changes go through `PhoneStore`, which applies the same rules as the Mac's daemon.
@MainActor
@Observable
final class PhoneModel: EmergencyUnlocking {
    private(set) var data = PhoneData()
    private(set) var isAuthorized = false
    /// iOS watches a limited number of schedules. False when some of them start only while the app is open.
    private(set) var watchesAllSchedules = true
    private(set) var isSyncOn = false
    var hasFinishedSetup = false {
        didSet { defaults.set(hasFinishedSetup, forKey: Self.setupKey) }
    }
    /// Websites whose app is on this device, as far as iOS tells.
    private(set) var installedSites: Set<String> = []
    /// Websites whose apps the user was asked about, so Home asks once for each.
    private(set) var offeredSites: Set<String> = [] {
        didSet { if !Self.isDemo { defaults.set(offeredSites.sorted(), forKey: Self.offeredSitesKey) } }
    }
    var errorMessage: String?

    let cloudSync: CloudSync
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let networkClock = NetworkClock()
    @ObservationIgnored private lazy var deviceID = DeviceID.load(from: defaults)
    @ObservationIgnored private var authorizationUpdates: AnyCancellable?
    @ObservationIgnored private var lastPushed: SyncSnapshot?
    /// False when the saved file could not be read. Syncing then would delete lists on every device.
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private let launchedAt = ContinuousClock.now
    /// How long iOS may take after launch to say that access is on.
    private static let authorizationGrace: Duration = .seconds(10)

    private static let setupKey = "hasFinishedSetup"
    private static let syncKey = "sync"
    private static let offeredSitesKey = "offeredSites"

    #if DEBUG
    static let isDemo = ProcessInfo.processInfo.arguments.contains("-demo")
    #else
    static let isDemo = false
    #endif

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        cloudSync = CloudSync(storageURL: .applicationSupportDirectory.appending(path: "sync.json"))
        hasFinishedSetup = defaults.bool(forKey: Self.setupKey)
        isSyncOn = defaults.bool(forKey: Self.syncKey)
        if !Self.isDemo { offeredSites = Set(defaults.stringArray(forKey: Self.offeredSitesKey) ?? []) }
        isAuthorized = Self.isDemo
        update()
        guard !Self.isDemo else {
            findInstalledApps()
            return
        }

        // The status is unknown for a moment after launch and changes when the user turns access off in Settings.
        authorizationUpdates = AuthorizationCenter.shared.$authorizationStatus.receive(on: DispatchQueue.main).sink { [weak self] status in
            MainActor.assumeIsolated { self?.authorizationChanged(to: status) }
        }
        if isSyncOn { startSync(isResuming: true) }
    }

    // MARK: Reading

    var state: WillpowerState { data.state }
    var clockOffset: TimeInterval { state.clockOffset }
    var now: Date { Date().addingTimeInterval(clockOffset) }
    var lists: [BlocklistConfig] { DaemonCore.desiredLists(in: state) }
    var settings: SyncedSettings { Commitment.requestedSettings(in: state) }
    var runningBlocks: [ActiveBlock] { state.activeBlocks.filter { $0.isRunning(at: now) } }
    var areAppsKept: Bool { state.mustKeepApps(at: now) }
    /// The switch as the user left it, including a change that still waits.
    var preventsAppDeletion: Bool { Commitment.requestedAppDeletionPrevention(in: state) }

    var isEmergencyUnlockEnabled: Bool { state.emergencyUnlockEnabled }
    var emergencyAvailability: EmergencyUnlock.Availability { EmergencyUnlock.availability(in: state, now: now) }
    var emergencyRequest: EmergencyRequest? { state.emergencyRequest }

    var otherDevices: [SyncedDevice] { cloudSync.devices.others(than: deviceID, now: now) }

    func list(_ id: UUID) -> BlocklistConfig? { lists.first { $0.id == id } }
    func block(for listId: UUID) -> ActiveBlock? { runningBlocks.first { $0.blocklistId == listId } }
    func selection(for listId: UUID) -> AppSelection { data.apps.desired(for: listId) }
    /// The apps picked for a list and the ones its websites bring along.
    func blockedApps(of list: BlocklistConfig) -> AppSelection {
        selection(for: list.id).union(data.apps.desiredApps(blockedWith: list.domains))
    }
    func hasContent(_ list: BlocklistConfig) -> Bool { list.hasContent || !selection(for: list.id).isEmpty }

    func name(of block: ActiveBlock) -> String {
        list(block.blocklistId)?.name ?? state.name(of: block) ?? "A block from another device"
    }

    func pendingChange(forList id: UUID) -> PendingChange? {
        state.pendingChanges.first { if case .list(id, _) = $0.target { true } else { false } }
    }

    /// Lists with apps or picked websites that stay blocked until the wait is over.
    var listsLosingApps: [(list: BlocklistConfig, appliesAt: Date)] {
        lists.compactMap { list in data.apps.pending[list.id].map { (list, $0.appliesAt) } }
    }

    /// Every website that can be blocked here, and ones that already have an app.
    var siteApps: [SiteApp] {
        let sites = Set(data.apps.sites.keys).union(data.apps.pendingSites.keys)
        return DaemonCore.sorted(Set(DaemonCore.siteApps(in: state)).union(sites.map(SiteCatalog.app(for:))))
    }

    /// Installed apps that stay open while their website is blocked, and that the user was not asked about yet.
    var appsToOffer: [SiteApp] {
        DaemonCore.siteApps(in: state, withoutOwnApps: true).filter {
            installedSites.contains($0.site) && data.apps.desired(forSite: $0.site).isEmpty && !offeredSites.contains($0.site)
        }
    }

    /// Known apps without a choice, except those iOS says are not installed.
    var appsToChoose: [SiteApp] { siteApps.filter { mayNeedApp($0, in: data.apps) } }

    /// The apps of a template that are not chosen yet.
    func appsToChoose(for domains: [String], in rules: DeviceAppRules<AppSelection>) -> [SiteApp] {
        DaemonCore.sorted(Set(domains.map(SiteCatalog.app(for:)))).filter { mayNeedApp($0, in: rules) }
    }

    private func mayNeedApp(_ app: SiteApp, in rules: DeviceAppRules<AppSelection>) -> Bool {
        app.appName != nil && rules.desired(forSite: app.site).isEmpty && (app.scheme == nil || installedSites.contains(app.site))
    }

    func siteChoices(for steps: [AppGuideStep]) -> [String: AppSelection] {
        Dictionary(uniqueKeysWithValues: steps.map { ($0.id, data.apps.desired(forSite: $0.id)) })
    }

    var sitesLosingApps: [(app: SiteApp, appliesAt: Date)] {
        siteApps.compactMap { app in data.apps.pendingSites[app.site].map { (app, $0.appliesAt) } }
    }

    // MARK: Changing

    /// Runs the rules, applies them to Screen Time, and tells the other devices.
    @discardableResult
    private func update(network: Date? = nil, ended: [UUID] = [], _ change: (inout PhoneData, _ now: Date) -> Void = { _, _ in }) -> Bool {
        do {
            data = try PhoneStore.update(network: network, change)
            isLoaded = true
        } catch {
            errorMessage = "Willpower couldn't read or save its data. Blocks that run stay on. \(error.localizedDescription)"
            return false
        }
        if isAuthorized && !Self.isDemo {
            let isComplete = PhoneEnforcer.enforce(data)
            if isComplete != watchesAllSchedules { watchesAllSchedules = isComplete }
        }
        push(ended: ended)
        return true
    }

    private func send(_ command: DaemonCommand, ended: [UUID] = []) {
        update(ended: ended) { data, now in _ = DaemonCore.apply(command, to: &data.state, now: now) }
    }

    /// Apple deprecated `canOpenURL` in iOS 27, where it still works. If it stops, Home offers nothing, and the user can
    /// still choose every app in Settings.
    func findInstalledApps() {
        let installed = Set(SiteCatalog.detectableApps.filter { app in
            Self.isDemo || app.scheme.flatMap { URL(string: "\($0)://") }.map(UIApplication.shared.canOpenURL) == true
        }.map(\.site))
        if installed != installedSites { installedSites = installed }
    }

    /// Called while the app is open, and when iOS wakes it in the background.
    func refresh() async {
        await networkClock.refresh(isUrgent: state.clock?.isVerified != true)
        update(network: await networkClock.takeTime())
    }

    /// Saves a list the user has reviewed, with the apps picked for this device and for its websites.
    func create(_ list: BlocklistConfig, selection: AppSelection, siteApps: [String: AppSelection] = [:]) {
        update { data, now in
            _ = DaemonCore.apply(.updateBlocklists(DaemonCore.desiredLists(in: data.state) + [list]), to: &data.state, now: now)
            data.apps.set(selection, for: list.id, commitmentDelay: data.state.commitmentDelay, now: now)
            Self.save(siteApps, to: &data, now: now)
        }
    }

    func change(_ listId: UUID, _ edit: (inout BlocklistConfig) -> Void) {
        var updated = lists
        guard let index = updated.firstIndex(where: { $0.id == listId }) else { return }
        edit(&updated[index])
        guard updated[index] != lists[index] else { return }
        updated[index].updatedAt = Date()
        send(.updateBlocklists(updated))
    }

    func deleteList(_ listId: UUID) {
        send(.updateBlocklists(lists.filter { $0.id != listId }))
    }

    func setSelection(_ selection: AppSelection, for listId: UUID) {
        update { data, now in
            data.apps.set(selection, for: listId, commitmentDelay: data.state.commitmentDelay, now: now)
        }
    }

    func undoSelection(for listId: UUID) {
        update { data, _ in data.apps.undo(listId) }
    }

    func saveSiteApps(_ siteApps: [String: AppSelection]) {
        guard !siteApps.isEmpty else { return }
        update { data, now in Self.save(siteApps, to: &data, now: now) }
    }

    private static func save(_ siteApps: [String: AppSelection], to data: inout PhoneData, now: Date) {
        for (site, selection) in siteApps {
            data.apps.set(selection, forSite: site, commitmentDelay: data.state.commitmentDelay, now: now)
        }
    }

    func undoSelection(for app: SiteApp) {
        update { data, _ in data.apps.undo(site: app.site) }
    }

    func stopOffering(_ sites: [String]) {
        if !offeredSites.isSuperset(of: sites) { offeredSites.formUnion(sites) }
    }

    func start(_ list: BlocklistConfig, seconds: Int, isLocked: Bool, isLocalOnly: Bool) {
        send(.activateBlocklist(blocklistId: list.id, trigger: .timeBased(TimeBasedTrigger(durationSeconds: seconds)),
                                isLocked: isLocked, isLocalOnly: isLocalOnly))
    }

    func extend(_ block: ActiveBlock, seconds: Int) {
        guard let end = block.expiresAt else { return }
        send(.extendBlock(blocklistId: block.blocklistId, until: end.addingTimeInterval(TimeInterval(seconds))))
    }

    func end(_ block: ActiveBlock) {
        guard !block.isLocked else { return }
        send(.deactivateBlocklist(blocklistId: block.blocklistId), ended: [block.id])
    }

    func setCommitmentDelay(_ seconds: Int) { send(.updateCommitmentDelay(seconds: seconds)) }
    func setEmergencyUnlockEnabled(_ isEnabled: Bool) { send(.setEmergencyUnlockEnabled(isEnabled: isEnabled)) }
    func setAllowlistsEnabled(_ isEnabled: Bool) { send(.setAllowlistsEnabled(isEnabled: isEnabled)) }
    func setAppDeletionPrevented(_ isPrevented: Bool) { send(.setAppDeletionPrevented(isPrevented: isPrevented)) }
    func requestEmergencyUnlock(of block: ActiveBlock) { send(.requestEmergencyUnlock(blockId: block.id)) }
    func confirmEmergencyUnlock(of block: ActiveBlock) { send(.confirmEmergencyUnlock(blockId: block.id)) }
    func cancelEmergencyUnlock() { send(.cancelEmergencyUnlock) }

    /// Goes back to the rules still in force. Undoing only tightens, so it takes effect at once.
    func undo(_ change: PendingChange) {
        switch change.target {
        case .list(let id, _):
            guard let enforced = state.blocklists.first(where: { $0.id == id }) else { return }
            var updated = lists
            if let index = updated.firstIndex(where: { $0.id == id }) { updated[index] = enforced } else { updated.append(enforced) }
            send(.updateBlocklists(updated))
        case .trigger(let id, _):
            guard let enforced = state.independentTriggers.first(where: { $0.id == id }) else { return }
            var updated = DaemonCore.desiredTriggers(in: state)
            if let index = updated.firstIndex(where: { $0.id == id }) { updated[index] = enforced } else { updated.append(enforced) }
            send(.updateIndependentTriggers(updated))
        case .dailyReset:
            send(.updateDailyResetTime(hour: state.dailyResetHour, minute: state.dailyResetMinute))
        case .commitmentDelay:
            setCommitmentDelay(state.commitmentDelay)
        case .emergencyUnlock:
            setEmergencyUnlockEnabled(false)
        case .appDeletion:
            setAppDeletionPrevented(true)
        }
    }

    // MARK: Screen Time access

    func requestAuthorization() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            authorizationChanged(to: AuthorizationCenter.shared.authorizationStatus)
        } catch FamilyControlsError.authorizationCanceled {
            return
        } catch {
            errorMessage = "Screen Time access was not granted. \(error.localizedDescription)"
        }
    }

    /// Waits until it is clear whether access is on, so a background refresh does not end without reporting it.
    func waitForAuthorization() async {
        while !isAuthorizationKnown, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
    }

    private var isAuthorizationKnown: Bool { isAuthorized || ContinuousClock.now - launchedAt > Self.authorizationGrace }

    private func authorizationChanged(to status: AuthorizationStatus) {
        let isAllowed = switch status {
        case .notDetermined, .denied: false
        default: true
        }
        guard isAllowed != isAuthorized else { return }
        isAuthorized = isAllowed
        // Turning access off clears every setting, so put running blocks back as soon as it returns.
        update()
    }

    // MARK: Sync

    func setSync(_ isOn: Bool) {
        guard isOn != isSyncOn else { return }
        isSyncOn = isOn
        defaults.set(isOn, forKey: Self.syncKey)
        if isOn {
            startSync(isResuming: false)
        } else {
            cloudSync.stop()
            lastPushed = nil
        }
    }

    private func startSync(isResuming: Bool) {
        guard isLoaded, !Self.isDemo else { return }
        cloudSync.onRemoteChange = { [weak self] snapshot, ended in self?.apply(snapshot, ended: ended) }
        let snapshot = localSnapshot
        lastPushed = snapshot
        cloudSync.start(with: snapshot, isResuming: isResuming, now: now)
        UIApplication.shared.registerForRemoteNotifications()
    }

    private func push(ended: [UUID]) {
        guard isLoaded, cloudSync.isOn else { return }
        let snapshot = localSnapshot
        guard snapshot != lastPushed || !ended.isEmpty else { return }
        lastPushed = snapshot
        cloudSync.push(snapshot, ended: ended, now: now)
    }

    private var localSnapshot: SyncSnapshot {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let hour = floor(now.timeIntervalSince1970 / 3_600) * 3_600
        return SyncSnapshot(
            lists: lists,
            triggers: DaemonCore.desiredTriggers(in: state),
            blocks: SyncSnapshot.shareable(runningBlocks),
            unlocks: state.releases,
            settings: settings,
            // The other devices warn at once when access is off, so say nothing until that is certain.
            devices: !isAuthorizationKnown ? [] : [SyncedDevice(id: deviceID, name: UIDevice.current.name, kind: isPad ? .pad : .phone,
                                   lastSeen: Date(timeIntervalSince1970: hour), isProtected: isAuthorized || !hasFinishedSetup)]
        )
    }

    private func apply(_ remote: SyncSnapshot, ended: Set<UUID>) {
        update { data, now in
            var commands: [DaemonCommand] = []
            let lists = DaemonCore.desiredLists(in: data.state)
            let triggers = DaemonCore.desiredTriggers(in: data.state)
            let settings = Commitment.requestedSettings(in: data.state)
            let newLists = remote.lists(replacing: lists)
            let newTriggers = remote.triggers(replacing: triggers)
            if newLists != lists { commands.append(.updateBlocklists(newLists)) }
            if newTriggers != triggers { commands.append(.updateIndependentTriggers(newTriggers)) }
            if let new = remote.settings {
                if (new.dailyResetHour, new.dailyResetMinute) != (settings.dailyResetHour, settings.dailyResetMinute) {
                    commands.append(.updateDailyResetTime(hour: new.dailyResetHour, minute: new.dailyResetMinute))
                }
                if new.commitmentDelay != settings.commitmentDelay { commands.append(.updateCommitmentDelay(seconds: new.commitmentDelay)) }
                if new.emergencyUnlockEnabled != settings.emergencyUnlockEnabled {
                    commands.append(.setEmergencyUnlockEnabled(isEnabled: new.emergencyUnlockEnabled))
                }
                if new.allowlistsEnabled != settings.allowlistsEnabled { commands.append(.setAllowlistsEnabled(isEnabled: new.allowlistsEnabled)) }
            }
            for command in commands + remote.blockCommands(for: data.state, ended: ended, now: now) {
                _ = DaemonCore.apply(command, to: &data.state, now: now)
            }
        }
    }
}
