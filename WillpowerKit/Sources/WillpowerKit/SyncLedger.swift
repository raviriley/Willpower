import Foundation

/// One synced thing: a list, a trigger, a running block, an emergency unlock, the settings, or a device.
public struct SyncItem: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case list, trigger, block, unlock, settings, device
    }

    public var id: String
    public var kind: Kind
    public var modifiedAt: Date
    /// The encoded value, or nil once the thing was deleted.
    public var payload: Data?

    public init(id: String, kind: Kind, modifiedAt: Date, payload: Data?) {
        self.id = id
        self.kind = kind
        self.modifiedAt = modifiedAt
        self.payload = payload
    }

    public static func id(_ kind: Kind, _ uuid: UUID) -> String { "\(kind.rawValue)-\(uuid.uuidString)" }
}

public struct SyncedSettings: Codable, Sendable, Equatable {
    public var dailyResetHour: Int
    public var dailyResetMinute: Int
    public var commitmentDelay: Int
    public var emergencyUnlockEnabled: Bool
    /// Nil when a version without this setting wrote them. Each device then keeps the wait it has.
    public var emergencyUnlockWait: Int?
    public var allowlistsEnabled: Bool

    public init(dailyResetHour: Int = 5, dailyResetMinute: Int = 0, commitmentDelay: Int = 0, emergencyUnlockEnabled: Bool = false,
                emergencyUnlockWait: Int? = EmergencyUnlock.defaultWait, allowlistsEnabled: Bool = false) {
        self.dailyResetHour = dailyResetHour
        self.dailyResetMinute = dailyResetMinute
        self.commitmentDelay = commitmentDelay
        self.emergencyUnlockEnabled = emergencyUnlockEnabled
        self.emergencyUnlockWait = emergencyUnlockWait
        self.allowlistsEnabled = allowlistsEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dailyResetHour = try container.decode(Int.self, forKey: .dailyResetHour)
        dailyResetMinute = try container.decode(Int.self, forKey: .dailyResetMinute)
        commitmentDelay = try container.decode(Int.self, forKey: .commitmentDelay)
        emergencyUnlockEnabled = try container.decode(Bool.self, forKey: .emergencyUnlockEnabled)
        emergencyUnlockWait = try container.decodeIfPresent(Int.self, forKey: .emergencyUnlockWait)
        // Early 2.0 builds synced settings without this.
        allowlistsEnabled = try container.decodeIfPresent(Bool.self, forKey: .allowlistsEnabled) ?? false
    }

    var hasDefaultResetTime: Bool {
        (dailyResetHour, dailyResetMinute) == (SyncedSettings().dailyResetHour, SyncedSettings().dailyResetMinute)
    }

    /// Compared in order: a longer Commitment first, then no emergency unlock, then a longer wait for one.
    var strictness: [Int] { [commitmentDelay, emergencyUnlockEnabled ? 0 : 1, emergencyUnlockWait ?? EmergencyUnlock.defaultWait] }
}

/// What each device tells the others about itself, so a phone whose protection was switched off shows up on the Mac.
public struct SyncedDevice: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case mac, phone, pad }

    public var id: UUID
    public var name: String
    public var kind: Kind
    public var lastSeen: Date
    public var isProtected: Bool

    public init(id: UUID, name: String, kind: Kind, lastSeen: Date, isProtected: Bool) {
        self.id = id
        self.name = name
        self.kind = kind
        self.lastSeen = lastSeen
        self.isProtected = isProtected
    }
}

extension [SyncedDevice] {
    /// A device that stays silent this long was probably sold or erased.
    static let longestSilence: TimeInterval = 30 * 86_400

    /// The user's other devices that are still in use.
    public func others(than id: UUID, now: Date) -> [SyncedDevice] {
        filter { $0.id != id && now < $0.lastSeen.addingTimeInterval(Self.longestSilence) }
    }
}

/// The synced values in their own types.
public struct SyncSnapshot: Sendable, Equatable {
    public var lists: [BlocklistConfig]
    public var triggers: [IndependentTrigger]
    public var blocks: [ActiveBlock]
    /// Emergency unlocks of the last week.
    public var unlocks: [BlockRelease]
    public var settings: SyncedSettings?
    public var devices: [SyncedDevice]
    /// Lists and triggers a newer version of Willpower wrote, which this one cannot read.
    var unreadable: Set<UUID> = []

    public init(lists: [BlocklistConfig] = [], triggers: [IndependentTrigger] = [], blocks: [ActiveBlock] = [],
                unlocks: [BlockRelease] = [], settings: SyncedSettings? = nil, devices: [SyncedDevice] = []) {
        self.lists = lists
        self.triggers = triggers
        self.blocks = blocks
        self.unlocks = unlocks
        self.settings = settings
        self.devices = devices
    }

    /// Blocks other devices should join. Every device runs schedules by itself.
    public static func shareable(_ blocks: [ActiveBlock]) -> [ActiveBlock] {
        blocks.filter { !$0.isLocalOnly && $0.reason != .scheduleBasedTrigger && $0.expiresAt != nil }
    }
}

/// Merges changes from several devices without a server that understands them.
///
/// The newest edit of a list, trigger, or setting wins. Blocks merge toward the stricter version: the later
/// end and the lock win, and a block that was stopped or unlocked is never revived.
public struct SyncLedger: Codable, Sendable, Equatable {
    public private(set) var items: [String: SyncItem] = [:]
    /// Items other devices have not seen yet.
    public private(set) var unsent: Set<String> = []

    public init() {}

    // MARK: Local changes

    /// Records how the local values differ from the ledger. A list or trigger missing from `local` was deleted here.
    /// `devices` in `local` holds this device only.
    ///
    /// `isStart` is true for the first call after launch. The local lists may then come from an old backup, or be
    /// gone with the preferences, so nothing counts as deleted and only newer edits replace what the ledger holds.
    public mutating func record(_ local: SyncSnapshot, now: Date, isStart: Bool = false) {
        func isStale(_ kind: SyncItem.Kind, _ id: UUID, _ updatedAt: Date) -> Bool {
            isStart && items[SyncItem.id(kind, id)].map { updatedAt <= $0.modifiedAt } ?? false
        }
        for list in local.lists where !isStale(.list, list.id, list.updatedAt) {
            var list = list
            list.isActive = false
            recordValue(list, kind: .list, id: list.id, modifiedAt: list.updatedAt, now: now) { $0.hasSameRules(as: list) }
        }
        for trigger in local.triggers where !isStale(.trigger, trigger.id, trigger.updatedAt) {
            recordValue(trigger, kind: .trigger, id: trigger.id, modifiedAt: trigger.updatedAt, now: now) {
                var copy = $0
                copy.updatedAt = trigger.updatedAt
                return copy == trigger
            }
        }
        if let settings = local.settings {
            // A device that turns sync on must not overrule the settings of the others, so its first
            // copy counts as ancient, and settings nobody touched as older still.
            let isFirst = items[SyncItem.id(.settings, Self.settingsID)] == nil
            let ancient = Date(timeIntervalSince1970: settings == SyncedSettings() ? 0 : 1)
            if isFirst || !isStart {
                recordValue(settings, kind: .settings, id: Self.settingsID, modifiedAt: isFirst ? ancient : now, now: now) {
                    // A missing wait alone is no edit, or a device that just updated would overrule newer settings from the others.
                    var known = $0
                    known.emergencyUnlockWait = known.emergencyUnlockWait ?? EmergencyUnlock.defaultWait
                    return known == settings
                }
            }
        }
        for device in local.devices {
            recordValue(device, kind: .device, id: device.id, modifiedAt: now, now: now) {
                $0.name == device.name && $0.isProtected == device.isProtected && device.lastSeen.timeIntervalSince($0.lastSeen) < 3_600
            }
        }

        if !isStart {
            let localIDs = Set(local.lists.map { SyncItem.id(.list, $0.id) } + local.triggers.map { SyncItem.id(.trigger, $0.id) })
            for item in items.values where [.list, .trigger].contains(item.kind) && item.payload != nil && !localIDs.contains(item.id) && Self.isReadable(item) {
                put(SyncItem(id: item.id, kind: item.kind, modifiedAt: now, payload: nil))
            }
        }
        recordUnlocks(local.unlocks, now: now)
        recordBlocks(local.blocks, now: now)
    }

    /// False when a newer version of Willpower wrote the item in a form this one does not know.
    private static func isReadable(_ item: SyncItem) -> Bool {
        guard item.payload != nil else { return true }
        switch item.kind {
        case .list: return decode(item, as: BlocklistConfig.self) != nil
        case .trigger: return decode(item, as: IndependentTrigger.self) != nil
        case .block: return decode(item, as: ActiveBlock.self) != nil
        case .unlock: return decode(item, as: BlockRelease.self) != nil
        case .settings: return decode(item, as: SyncedSettings.self) != nil
        case .device: return decode(item, as: SyncedDevice.self) != nil
        }
    }

    /// `ended` holds unlocked blocks the user stopped here.
    public mutating func recordEnded(_ ended: [UUID], now: Date) {
        for id in ended.map({ SyncItem.id(.block, $0) }) where items[id]?.payload != nil {
            put(SyncItem(id: id, kind: .block, modifiedAt: now, payload: nil))
        }
    }

    private mutating func recordUnlocks(_ unlocks: [BlockRelease], now: Date) {
        for unlock in unlocks {
            let id = SyncItem.id(.unlock, unlock.blockId)
            if items[id] == nil { put(SyncItem(id: id, kind: .unlock, modifiedAt: now, payload: Self.encode(unlock))) }
            guard unlock.isLocalOnly != true else { continue }
            // A device must not get the block back once its schedule is allowed to run again.
            for item in items.values where item.kind == .block {
                if let block: ActiveBlock = Self.decode(item), unlock.covers(block) {
                    put(SyncItem(id: item.id, kind: .block, modifiedAt: now, payload: nil))
                }
            }
        }
        for item in items.values where item.kind == .unlock {
            if let unlock: BlockRelease = Self.decode(item), now >= unlock.releasedAt.addingTimeInterval(EmergencyUnlock.interval) {
                put(SyncItem(id: item.id, kind: .unlock, modifiedAt: now, payload: nil))
            }
        }
    }

    private mutating func recordBlocks(_ blocks: [ActiveBlock], now: Date) {
        for block in blocks {
            let id = SyncItem.id(.block, block.id)
            guard let existing = items[id] else {
                put(SyncItem(id: id, kind: .block, modifiedAt: now, payload: Self.encode(block)))
                continue
            }
            guard let shared: ActiveBlock = Self.decode(existing) else { continue }
            let stricter = Self.stricter(shared, block)
            if stricter != shared { put(SyncItem(id: id, kind: .block, modifiedAt: now, payload: Self.encode(stricter))) }
        }
        // A block that ran out keeps its end, or its marker would beat a later end from a device that was offline.
        let longAgo = now.addingTimeInterval(-[SyncedDevice].longestSilence)
        for item in items.values where item.kind == .block {
            if let block: ActiveBlock = Self.decode(item), block.isExpired(at: longAgo) {
                put(SyncItem(id: item.id, kind: .block, modifiedAt: now, payload: nil))
            }
        }
    }

    /// Settings with an earlier time come from a device that just turned sync on.
    private static let firstEdit = Date(timeIntervalSince1970: 60)

    private static let settingsID = UUID(uuidString: "00000000-0000-4000-8000-000000000000")!

    private mutating func recordValue<Value: Codable>(_ value: Value, kind: SyncItem.Kind, id: UUID, modifiedAt: Date, now: Date, isSame: (Value) -> Bool) {
        let id = SyncItem.id(kind, id)
        if let existing = items[id] {
            guard Self.isReadable(existing) else { return }
            if let known: Value = Self.decode(existing), isSame(known) { return }
            // An edit made here must be newer than what it replaces, whatever the clocks say.
            put(SyncItem(id: id, kind: kind, modifiedAt: max(modifiedAt, existing.modifiedAt.addingTimeInterval(0.001)), payload: Self.encode(value)))
        } else {
            put(SyncItem(id: id, kind: kind, modifiedAt: min(modifiedAt, now), payload: Self.encode(value)))
        }
    }

    private mutating func put(_ item: SyncItem) {
        items[item.id] = item
        unsent.insert(item.id)
    }

    // MARK: Remote changes

    public mutating func merge(_ remote: SyncItem) {
        guard let local = items[remote.id] else {
            items[remote.id] = remote
            return
        }
        let winner = Self.keepingChosenResetTime(Self.winner(local, remote), of: local, remote)
        items[remote.id] = winner
        if winner == remote {
            unsent.remove(remote.id)
        } else {
            unsent.insert(remote.id)
        }
    }

    public mutating func markSent(_ item: SyncItem) {
        // The item may have changed again while it was on its way.
        if items[item.id] == item { unsent.remove(item.id) }
    }

    public mutating func markAllUnsent() {
        unsent = Set(items.keys)
    }

    static func winner(_ local: SyncItem, _ remote: SyncItem) -> SyncItem {
        if local.kind == .block {
            guard let left: ActiveBlock = decode(local) else { return local.payload == remote.payload ? remote : local }
            guard let right: ActiveBlock = decode(remote) else { return remote }
            let merged = stricter(right, left)
            if merged == right { return remote }
            return SyncItem(id: local.id, kind: .block, modifiedAt: max(local.modifiedAt, remote.modifiedAt), payload: encode(merged))
        }
        if local.modifiedAt != remote.modifiedAt { return local.modifiedAt > remote.modifiedAt ? local : remote }
        if local.payload == remote.payload { return remote }
        // Settings changed before sync was on carry no time, so the stricter ones win.
        // Otherwise a device that joins could turn off Commitment on the others.
        if local.kind == .settings, let mine: SyncedSettings = decode(local), let theirs: SyncedSettings = decode(remote),
           mine.strictness != theirs.strictness {
            return theirs.strictness.lexicographicallyPrecedes(mine.strictness) ? local : remote
        }
        // Same moment, different edits: any rule works as long as every device picks the same one.
        return (local.payload ?? Data()).lexicographicallyPrecedes(remote.payload ?? Data()) ? remote : local
    }

    /// A device that joins loses to the settings of the others. But if they still have the default reset
    /// time, nobody chose it, and the one set on the joining device stays.
    private static func keepingChosenResetTime(_ winner: SyncItem, of local: SyncItem, _ remote: SyncItem) -> SyncItem {
        guard winner.kind == .settings else { return winner }
        let loser = winner == remote ? local : remote
        guard loser.modifiedAt < firstEdit, let joining: SyncedSettings = decode(loser), !joining.hasDefaultResetTime,
              var settings: SyncedSettings = decode(winner), settings.hasDefaultResetTime else { return winner }
        (settings.dailyResetHour, settings.dailyResetMinute) = (joining.dailyResetHour, joining.dailyResetMinute)
        return SyncItem(id: winner.id, kind: .settings, modifiedAt: winner.modifiedAt.addingTimeInterval(0.001), payload: encode(settings))
    }

    private static func stricter(_ base: ActiveBlock, _ other: ActiveBlock) -> ActiveBlock {
        var result = base
        if let end = result.expiresAt, let otherEnd = other.expiresAt { result.expiresAt = max(end, otherEnd) }
        result.isLocked = result.isLocked || other.isLocked
        return result
    }

    // MARK: Reading

    public func snapshot() -> SyncSnapshot {
        var snapshot = SyncSnapshot(
            lists: values(.list).sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) },
            triggers: values(.trigger).sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) },
            blocks: values(.block),
            unlocks: values(.unlock),
            settings: (values(.settings) as [SyncedSettings]).first,
            devices: (values(.device) as [SyncedDevice]).sorted { $0.name < $1.name }
        )
        snapshot.unreadable = Set(items.values.filter { [.list, .trigger].contains($0.kind) && !Self.isReadable($0) }
            .compactMap { UUID(uuidString: String($0.id.dropFirst($0.kind.rawValue.count + 1))) })
        return snapshot
    }

    public var endedBlocks: Set<UUID> {
        Set(items.values.filter { $0.kind == .block && $0.payload == nil }.compactMap { UUID(uuidString: String($0.id.dropFirst("block-".count))) })
    }

    private func values<Value: Codable>(_ kind: SyncItem.Kind) -> [Value] {
        items.values.filter { $0.kind == kind }.compactMap { item in Self.decode(item) as Value? }
    }

    private static func encode(_ value: some Encodable) -> Data? {
        try? JSONEncoder().encode(value)
    }

    private static func decode<Value: Decodable>(_ item: SyncItem, as type: Value.Type = Value.self) -> Value? {
        item.payload.flatMap { payload in try? JSONDecoder().decode(Value.self, from: payload) }
    }
}

extension SyncSnapshot {
    /// Commands that bring this device in line with the other devices.
    /// Settings come first, so that a new Commitment already covers a deletion that arrives with it.
    public func commands(for state: WillpowerState, ended: Set<UUID>, now: Date) -> [DaemonCommand] {
        var commands = settingCommands(for: state)
        let lists = DaemonCore.desiredLists(in: state), newLists = self.lists(replacing: lists)
        let triggers = DaemonCore.desiredTriggers(in: state), newTriggers = self.triggers(replacing: triggers)
        if newLists != lists { commands.append(.updateBlocklists(newLists)) }
        if newTriggers != triggers { commands.append(.updateIndependentTriggers(newTriggers)) }
        return commands + blockCommands(for: state, ended: ended, now: now)
    }

    private func settingCommands(for state: WillpowerState) -> [DaemonCommand] {
        guard let new = settings else { return [] }
        let current = Commitment.requestedSettings(in: state)
        var commands: [DaemonCommand] = []
        if (new.dailyResetHour, new.dailyResetMinute) != (current.dailyResetHour, current.dailyResetMinute) {
            commands.append(.updateDailyResetTime(hour: new.dailyResetHour, minute: new.dailyResetMinute))
        }
        if new.commitmentDelay != current.commitmentDelay { commands.append(.updateCommitmentDelay(seconds: new.commitmentDelay)) }
        if let wait = new.emergencyUnlockWait, wait != current.emergencyUnlockWait { commands.append(.setEmergencyUnlockWait(seconds: wait)) }
        if new.emergencyUnlockEnabled != current.emergencyUnlockEnabled {
            commands.append(.setEmergencyUnlockEnabled(isEnabled: new.emergencyUnlockEnabled))
        }
        if new.allowlistsEnabled != current.allowlistsEnabled { commands.append(.setAllowlistsEnabled(isEnabled: new.allowlistsEnabled)) }
        return commands
    }

    /// Commands that bring this device's running blocks in line with the other devices.
    public func blockCommands(for state: WillpowerState, ended: Set<UUID>, now: Date) -> [DaemonCommand] {
        // First, so that a block it covers is not started again below.
        let unlock: [DaemonCommand] = unlocks.filter { EmergencyUnlock.isNews($0, to: state, now: now) }.map { .adoptUnlock($0) }
        let running = state.activeBlocks.filter { $0.isRunning(at: now) }
        let adopt: [DaemonCommand] = blocks.compactMap { block in
            guard let end = block.expiresAt, end > now, !state.releases.contains(where: { $0.covers(block) }) else { return nil }
            if let mine = running.first(where: { $0.blocklistId == block.blocklistId }) {
                let isCovered = (mine.expiresAt.map { $0 >= end } ?? true) && (mine.isLocked || !block.isLocked)
                if isCovered || mine.mode != block.mode { return nil }
            }
            return .adoptBlock(block)
        }
        let stop: [DaemonCommand] = running
            .filter { ended.contains($0.id) && !$0.isLocked }
            .map { .deactivateBlocklist(blocklistId: $0.blocklistId) }
        return unlock + adopt + stop
    }

    /// The lists this device should have: the synced ones, and its own copy of any it cannot read in synced form.
    public func lists(replacing current: [BlocklistConfig]) -> [BlocklistConfig] {
        Self.ordered(lists + current.filter { unreadable.contains($0.id) }, like: current)
    }

    public func triggers(replacing current: [IndependentTrigger]) -> [IndependentTrigger] {
        Self.ordered(triggers + current.filter { unreadable.contains($0.id) }, like: current)
    }

    /// Puts synced values in the order this device already shows them, with new ones last.
    static func ordered<Value: Identifiable>(_ synced: [Value], like current: [Value]) -> [Value] {
        let position = Dictionary(current.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return synced.enumerated().sorted {
            (position[$0.element.id] ?? .max, $0.offset) < (position[$1.element.id] ?? .max, $1.offset)
        }.map(\.element)
    }
}
