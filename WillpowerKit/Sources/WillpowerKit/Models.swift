import Foundation

/// Whether a blocklist operates as a blocklist (block listed domains) or allow list (allow only listed domains)
public enum BlocklistMode: String, Codable, Sendable, Hashable {
    case block
    case allow
}

/// A Mac app, matched by bundle identifier so renaming or moving it changes nothing.
public struct BlockedApp: Codable, Sendable, Hashable, Identifiable {
    public var bundleIdentifier: String
    public var name: String
    public var id: String { bundleIdentifier }

    public init(bundleIdentifier: String, name: String) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }
}

public enum TriggerType: String, Codable, Sendable, CaseIterable {
    case timeBased
    case scheduleBased
    case visitCount
}

public struct TimeBasedTrigger: Codable, Sendable, Equatable {
    /// Block for N seconds from activation
    public var durationSeconds: Int?
    public var endTime: Date?

    public init(durationSeconds: Int? = nil, endTime: Date? = nil) {
        self.durationSeconds = durationSeconds
        self.endTime = endTime
    }
}

public struct ScheduleBasedTrigger: Codable, Sendable, Equatable {
    public struct ScheduleWindow: Codable, Sendable, Equatable, Identifiable {
        public var id: UUID
        public var startHour: Int
        public var startMinute: Int
        public var endHour: Int
        public var endMinute: Int
        public var weekdays: Set<Int>   // 1=Sunday, 2=Monday, ..., 7=Saturday

        public init(
            id: UUID = UUID(),
            startHour: Int,
            startMinute: Int,
            endHour: Int,
            endMinute: Int,
            weekdays: Set<Int>
        ) {
            self.id = id
            self.startHour = min(max(startHour, 0), 23)
            self.startMinute = min(max(startMinute, 0), 59)
            self.endHour = min(max(endHour, 0), 23)
            self.endMinute = min(max(endMinute, 0), 59)
            self.weekdays = weekdays.intersection(Self.everyday)
        }

        /// Imported files and other devices can hold any number, so this clamps like the other initializer.
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                id: try container.decode(UUID.self, forKey: .id),
                startHour: try container.decode(Int.self, forKey: .startHour),
                startMinute: try container.decode(Int.self, forKey: .startMinute),
                endHour: try container.decode(Int.self, forKey: .endHour),
                endMinute: try container.decode(Int.self, forKey: .endMinute),
                weekdays: try container.decode(Set<Int>.self, forKey: .weekdays)
            )
        }

        public static let weekdaysOnly: Set<Int> = [2, 3, 4, 5, 6]
        public static let weekendsOnly: Set<Int> = [1, 7]
        public static let everyday: Set<Int> = [1, 2, 3, 4, 5, 6, 7]
    }

    public var windows: [ScheduleWindow]

    public init(windows: [ScheduleWindow]) {
        self.windows = windows
    }
}

public enum BlockAction: Codable, Sendable, Hashable, Equatable {
    case blockDomain
    case activateBlocklist(blocklistId: UUID)
}

public struct URLPattern: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: UUID
    public var pattern: String
    /// If true, pattern is treated as regex; if false, substring match
    public var isRegex: Bool
    /// Domain to block when threshold is hit (e.g., "youtube.com")
    public var associatedDomain: String
    public var blockAction: BlockAction

    public init(
        id: UUID = UUID(),
        pattern: String,
        isRegex: Bool = false,
        associatedDomain: String,
        blockAction: BlockAction = .blockDomain
    ) {
        self.id = id
        self.pattern = pattern
        self.isRegex = isRegex
        self.associatedDomain = associatedDomain
        self.blockAction = blockAction
    }

    public func matches(url: String) -> Bool {
        if isRegex {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
                return false
            }
            let range = NSRange(url.startIndex..., in: url)
            return regex.firstMatch(in: url, range: range) != nil
        } else {
            return url.lowercased().contains(pattern.lowercased())
        }
    }
}

public struct VisitCountTrigger: Codable, Sendable, Equatable {
    public var urlPatterns: [URLPattern]
    public var maxVisits: Int
    public var blockDurationSeconds: Int

    public init(
        urlPatterns: [URLPattern],
        maxVisits: Int,
        blockDurationSeconds: Int
    ) {
        self.urlPatterns = urlPatterns
        self.maxVisits = maxVisits
        self.blockDurationSeconds = blockDurationSeconds
    }
}

/// A standalone visit-count trigger that is not attached to a blocklist
public struct IndependentTrigger: Codable, Sendable, Identifiable, Hashable, Equatable {
    public var id: UUID
    public var name: String
    public var urlPatterns: [URLPattern]
    public var maxVisits: Int
    public var blockDurationSeconds: Int
    public var isEnabled: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        urlPatterns: [URLPattern],
        maxVisits: Int,
        blockDurationSeconds: Int,
        isEnabled: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.urlPatterns = urlPatterns
        self.maxVisits = maxVisits
        self.blockDurationSeconds = blockDurationSeconds
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct TriggerConfig: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var type: TriggerType
    public var timeBased: TimeBasedTrigger?
    public var scheduleBased: ScheduleBasedTrigger?
    public var visitCount: VisitCountTrigger?
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        type: TriggerType,
        timeBased: TimeBasedTrigger? = nil,
        scheduleBased: ScheduleBasedTrigger? = nil,
        visitCount: VisitCountTrigger? = nil,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.type = type
        self.timeBased = timeBased
        self.scheduleBased = scheduleBased
        self.visitCount = visitCount
        self.isEnabled = isEnabled
    }

    public static func timeBased(_ trigger: TimeBasedTrigger, isEnabled: Bool = true) -> TriggerConfig {
        TriggerConfig(type: .timeBased, timeBased: trigger, isEnabled: isEnabled)
    }

    public static func scheduleBased(_ trigger: ScheduleBasedTrigger, isEnabled: Bool = true) -> TriggerConfig {
        TriggerConfig(type: .scheduleBased, scheduleBased: trigger, isEnabled: isEnabled)
    }
}

public struct BlocklistConfig: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var domains: [String]
    /// Mac apps to quit while the list runs. Allowlists ignore them.
    public var apps: [BlockedApp]
    /// Words that block any page whose address contains them. Allowlists ignore them.
    public var keywords: [String]
    public var blocksAdultContent: Bool
    public var mode: BlocklistMode
    /// The saved form of `isStrict`, named as in 1.x.
    public var allowsAdditionsDuringBlock: Bool
    public var triggers: [TriggerConfig]
    public var isActive: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        domains: [String],
        apps: [BlockedApp] = [],
        keywords: [String] = [],
        blocksAdultContent: Bool = false,
        mode: BlocklistMode = .block,
        allowsAdditionsDuringBlock: Bool = true,
        triggers: [TriggerConfig] = [],
        isActive: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.domains = domains
        self.apps = apps
        self.keywords = keywords
        self.blocksAdultContent = blocksAdultContent
        self.mode = mode
        self.allowsAdditionsDuringBlock = allowsAdditionsDuringBlock
        self.triggers = triggers
        self.isActive = isActive
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        domains = try container.decode([String].self, forKey: .domains)
        apps = try container.decodeIfPresent([BlockedApp].self, forKey: .apps) ?? []
        keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
        blocksAdultContent = try container.decodeIfPresent(Bool.self, forKey: .blocksAdultContent) ?? false
        mode = try container.decodeIfPresent(BlocklistMode.self, forKey: .mode) ?? .block
        allowsAdditionsDuringBlock = try container.decodeIfPresent(Bool.self, forKey: .allowsAdditionsDuringBlock) ?? true
        triggers = try container.decode([TriggerConfig].self, forKey: .triggers)
        isActive = try container.decode(Bool.self, forKey: .isActive)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    /// Strict Mode. A site added to a strict allowlist stays blocked until the running block ends.
    public var isStrict: Bool {
        get { !allowsAdditionsDuringBlock }
        set { allowsAdditionsDuringBlock = !newValue }
    }

    /// False when starting the list would block nothing.
    public var hasContent: Bool {
        guard mode == .block else { return !domains.isEmpty }
        return !domains.isEmpty || !apps.isEmpty || !keywords.isEmpty || blocksAdultContent
    }

    /// Whole days since the list was created.
    public func daysKept(at now: Date) -> Int { max(0, Int(now.timeIntervalSince(createdAt) / 86_400)) }

    /// Compares what the list does, not when it was edited or whether it runs.
    public func hasSameRules(as other: BlocklistConfig) -> Bool {
        var copy = other
        copy.isActive = isActive
        copy.createdAt = createdAt
        copy.updatedAt = updatedAt
        return copy == self
    }
}

/// The other allowlists at the moment an allowlist was locked.
public struct AllowlistLock: Codable, Sendable, Equatable {
    /// Allowlist blocks that ran already. Their own addition setting decides about new sites.
    public var runningBlocks: Set<UUID>
    /// The sites of every allowlist, by list id. A list started later opens only these.
    public var sites: [String: [String]]
}

public struct ActiveBlock: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var blocklistId: UUID
    /// Independent trigger that started this block; nil for older state or other activation paths.
    public var triggerId: UUID?
    /// Domains being blocked or allowed (snapshot at activation time)
    public var domains: [String]
    public var apps: [BlockedApp]
    public var keywords: [String]
    public var blocksAdultContent: Bool
    public var mode: BlocklistMode
    /// False when the list was strict at the start, or became strict since. It never turns true again.
    public var allowsAdditions: Bool
    public var startedAt: Date
    /// When the block expires (nil = indefinite, e.g., schedule-based)
    public var expiresAt: Date?
    public var reason: BlockReason
    /// If true, block cannot be deactivated until expiration
    public var isLocked: Bool
    /// If true, the block is not copied to the user's other devices.
    public var isLocalOnly: Bool
    /// Set by `DaemonCore` on a locked allowlist.
    public var allowlistLock: AllowlistLock?

    public enum BlockReason: String, Codable, Sendable {
        case manualActivation
        case timeBasedTrigger
        case scheduleBasedTrigger
        case visitCountTrigger
    }

    public init(
        id: UUID = UUID(),
        blocklistId: UUID,
        domains: [String],
        apps: [BlockedApp] = [],
        keywords: [String] = [],
        blocksAdultContent: Bool = false,
        mode: BlocklistMode,
        allowsAdditions: Bool = true,
        startedAt: Date = Date(),
        expiresAt: Date?,
        reason: BlockReason,
        isLocked: Bool = true,
        isLocalOnly: Bool = false,
        triggerId: UUID? = nil
    ) {
        self.id = id
        self.blocklistId = blocklistId
        self.triggerId = triggerId
        self.domains = domains
        self.apps = apps
        self.keywords = keywords
        self.blocksAdultContent = blocksAdultContent
        self.mode = mode
        self.allowsAdditions = allowsAdditions
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.reason = reason
        self.isLocked = isLocked
        self.isLocalOnly = isLocalOnly
    }

    public init(list: BlocklistConfig, reason: BlockReason, startedAt: Date, expiresAt: Date?, isLocked: Bool, isLocalOnly: Bool = false, triggerId: UUID? = nil) {
        let isBlocklist = list.mode == .block
        self.init(blocklistId: list.id, domains: list.domains, apps: isBlocklist ? list.apps : [],
                  keywords: isBlocklist ? list.keywords : [], blocksAdultContent: isBlocklist && list.blocksAdultContent,
                  mode: list.mode, allowsAdditions: list.allowsAdditionsDuringBlock, startedAt: startedAt,
                  expiresAt: expiresAt, reason: reason, isLocked: isLocked, isLocalOnly: isLocalOnly, triggerId: triggerId)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        blocklistId = try container.decode(UUID.self, forKey: .blocklistId)
        triggerId = try container.decodeIfPresent(UUID.self, forKey: .triggerId)
        domains = try container.decode([String].self, forKey: .domains)
        apps = try container.decodeIfPresent([BlockedApp].self, forKey: .apps) ?? []
        keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
        blocksAdultContent = try container.decodeIfPresent(Bool.self, forKey: .blocksAdultContent) ?? false
        mode = try container.decodeIfPresent(BlocklistMode.self, forKey: .mode) ?? .block
        allowsAdditions = try container.decodeIfPresent(Bool.self, forKey: .allowsAdditions) ?? true
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
        reason = try container.decode(BlockReason.self, forKey: .reason)
        isLocked = try container.decode(Bool.self, forKey: .isLocked)
        isLocalOnly = try container.decodeIfPresent(Bool.self, forKey: .isLocalOnly) ?? false
        allowlistLock = try container.decodeIfPresent(AllowlistLock.self, forKey: .allowlistLock)
    }

    public func isRunning(at now: Date) -> Bool { !isExpired(at: now) }

    /// True while nothing but the end time or an emergency unlock can end the block.
    public func isHeld(at now: Date) -> Bool { isLocked && !isExpired(at: now) }

    /// The blocks as the user sees them. A trigger starts one for each website, and those show as one while they end together.
    public static func grouped(_ blocks: [ActiveBlock]) -> [[ActiveBlock]] {
        blocks.reduce(into: []) { groups, block in
            if let index = groups.firstIndex(where: { $0[0].showsAsOne(with: block) }) {
                groups[index].append(block)
            } else {
                groups.append([block])
            }
        }
    }

    private func showsAsOne(with other: ActiveBlock) -> Bool {
        triggerId != nil && triggerId == other.triggerId && mode == other.mode && expiresAt == other.expiresAt && isLocked == other.isLocked
    }

    /// True when deleting the block's list ends it. A visit limit can block a website that is on no list.
    func endsWithoutList(at now: Date) -> Bool { reason != .visitCountTrigger && !isHeld(at: now) }

    public func isExpired(at now: Date) -> Bool {
        guard let expiresAt else { return false }
        return now >= expiresAt
    }
}

public struct VisitRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var patternId: UUID
    public var pattern: String
    public var visitCount: Int
    public var lastVisitAt: Date
    public var firstVisitAt: Date
    /// When the last scheduled daily reset occurred (nil = never reset)
    public var lastDailyResetDate: Date?

    public init(
        id: UUID = UUID(),
        patternId: UUID,
        pattern: String,
        visitCount: Int = 0,
        lastVisitAt: Date = Date(),
        firstVisitAt: Date = Date(),
        lastDailyResetDate: Date? = nil
    ) {
        self.id = id
        self.patternId = patternId
        self.pattern = pattern
        self.visitCount = visitCount
        self.lastVisitAt = lastVisitAt
        self.firstVisitAt = firstVisitAt
        self.lastDailyResetDate = lastDailyResetDate
    }

    public mutating func recordVisit(at now: Date) {
        visitCount += 1
        lastVisitAt = now
    }

    public mutating func reset(at now: Date) {
        visitCount = 0
        firstVisitAt = now
        lastVisitAt = now
    }

    public mutating func dailyReset(at now: Date) {
        reset(at: now)
        lastDailyResetDate = now
    }
}

/// A change that weakens the setup and waits out the commitment period.
public struct PendingChange: Codable, Sendable, Equatable, Identifiable {
    public enum Target: Codable, Sendable, Equatable {
        /// `desired` is nil when the list was deleted.
        case list(listId: UUID, desired: BlocklistConfig?)
        case trigger(triggerId: UUID, desired: IndependentTrigger?)
        case dailyReset(hour: Int, minute: Int)
        case commitmentDelay(seconds: Int)
        case emergencyUnlock
        case emergencyUnlockWait(seconds: Int)
        case appDeletion
    }

    public var target: Target
    public var requestedAt: Date
    public var appliesAt: Date

    public init(target: Target, requestedAt: Date, appliesAt: Date) {
        self.target = target
        self.requestedAt = requestedAt
        self.appliesAt = appliesAt
    }

    /// One pending change exists per target.
    public var id: String {
        switch target {
        case .list(let id, _): return "list-\(id.uuidString)"
        case .trigger(let id, _): return "trigger-\(id.uuidString)"
        case .dailyReset: return "dailyReset"
        case .commitmentDelay: return "commitmentDelay"
        case .emergencyUnlock: return "emergencyUnlock"
        case .emergencyUnlockWait: return "emergencyUnlockWait"
        case .appDeletion: return "appDeletion"
        }
    }
}

public struct EmergencyRequest: Codable, Sendable, Equatable {
    public var blockId: UUID
    public var requestedAt: Date
    /// When the unlock can be confirmed.
    public var opensAt: Date
    /// When an unconfirmed request lapses.
    public var closesAt: Date
}

/// A confirmed emergency unlock. Sync carries it to the other devices, which end the block too.
///
/// It keeps its list from starting again until the ended block would have ended, or for a day if that is sooner.
public struct BlockRelease: Codable, Sendable, Equatable {
    public var blockId: UUID
    public var listId: UUID
    public var releasedAt: Date
    public var until: Date
    /// True when the ended block ran on one device only. The others then only count the unlock.
    public var isLocalOnly: Bool?
    /// Seconds between asking and confirming. Nil from 2.0.0, where the wait was always the default one.
    public var waited: Int?

    /// True for the ended block, for blocks on the same list that already ran on other devices, and for a
    /// schedule that a device started before it heard of the unlock.
    func covers(_ block: ActiveBlock) -> Bool {
        if block.id == blockId { return true }
        guard block.blocklistId == listId else { return false }
        return block.startedAt <= releasedAt || (block.reason == .scheduleBasedTrigger && block.startedAt < until)
    }
}

public struct WillpowerState: Codable, Sendable {
    public var blocklists: [BlocklistConfig]
    public var independentTriggers: [IndependentTrigger]
    public var activeBlocks: [ActiveBlock]
    public var visitRecords: [VisitRecord]
    public var lastUpdated: Date
    public var daemonVersion: String
    public var dailyResetHour: Int
    public var dailyResetMinute: Int
    /// How long a change that weakens the setup waits. Zero means changes apply at once.
    public var commitmentDelay: Int
    public var pendingChanges: [PendingChange]
    public var emergencyUnlockEnabled: Bool
    /// How long an emergency unlock takes to open, in seconds.
    public var emergencyUnlockWait: Int
    public var emergencyRequest: EmergencyRequest?
    /// When unlocks were used, on any synced device.
    public var emergencyUnlocks: [Date]
    public var releases: [BlockRelease]
    /// iPhone only. Keeps every app on the device while Commitment is on. A locked block always does.
    public var preventsAppDeletion: Bool
    /// Whether the user can create allowlists. Off until they have read what an allowlist does.
    public var allowlistsEnabled: Bool
    public var clock: ClockAnchor?
    /// Trusted time minus the system clock when the state was written.
    public var clockOffset: TimeInterval
    /// Lists that block apps only this device knows, such as iPhone apps picked with Screen Time.
    public var listsWithDeviceApps: Set<UUID>

    private enum CodingKeys: String, CodingKey {
        case blocklists, independentTriggers, activeBlocks, visitRecords
        case lastUpdated, daemonVersion, dailyResetHour, dailyResetMinute
        case commitmentDelay, pendingChanges, emergencyUnlockEnabled, emergencyUnlockWait, emergencyRequest
        case emergencyUnlocks, releases, preventsAppDeletion, allowlistsEnabled, clock, clockOffset, listsWithDeviceApps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        blocklists = try container.decode([BlocklistConfig].self, forKey: .blocklists)
        independentTriggers = try container.decode([IndependentTrigger].self, forKey: .independentTriggers)
        activeBlocks = try container.decode([ActiveBlock].self, forKey: .activeBlocks)
        visitRecords = try container.decode([VisitRecord].self, forKey: .visitRecords)
        lastUpdated = try container.decode(Date.self, forKey: .lastUpdated)
        daemonVersion = try container.decode(String.self, forKey: .daemonVersion)
        let decodedHour = try container.decodeIfPresent(Int.self, forKey: .dailyResetHour) ?? 5
        let decodedMinute = try container.decodeIfPresent(Int.self, forKey: .dailyResetMinute) ?? 0
        (dailyResetHour, dailyResetMinute) = Self.clampedResetTime(hour: decodedHour, minute: decodedMinute)
        commitmentDelay = max(0, try container.decodeIfPresent(Int.self, forKey: .commitmentDelay) ?? 0)
        pendingChanges = try container.decodeIfPresent([PendingChange].self, forKey: .pendingChanges) ?? []
        emergencyUnlockEnabled = try container.decodeIfPresent(Bool.self, forKey: .emergencyUnlockEnabled) ?? false
        emergencyUnlockWait = EmergencyUnlock.clampedWait(try container.decodeIfPresent(Int.self, forKey: .emergencyUnlockWait) ?? EmergencyUnlock.defaultWait)
        emergencyRequest = try container.decodeIfPresent(EmergencyRequest.self, forKey: .emergencyRequest)
        emergencyUnlocks = try container.decodeIfPresent([Date].self, forKey: .emergencyUnlocks) ?? []
        releases = try container.decodeIfPresent([BlockRelease].self, forKey: .releases) ?? []
        preventsAppDeletion = try container.decodeIfPresent(Bool.self, forKey: .preventsAppDeletion) ?? true
        allowlistsEnabled = try container.decodeIfPresent(Bool.self, forKey: .allowlistsEnabled) ?? false
        clock = try container.decodeIfPresent(ClockAnchor.self, forKey: .clock)
        clockOffset = try container.decodeIfPresent(TimeInterval.self, forKey: .clockOffset) ?? 0
        listsWithDeviceApps = try container.decodeIfPresent(Set<UUID>.self, forKey: .listsWithDeviceApps) ?? []
    }

    static func clampedResetTime(hour: Int, minute: Int) -> (hour: Int, minute: Int) {
        (min(max(hour, 0), 23), min(max(minute, 0), 59))
    }

    public init(
        blocklists: [BlocklistConfig] = [],
        independentTriggers: [IndependentTrigger] = [],
        activeBlocks: [ActiveBlock] = [],
        visitRecords: [VisitRecord] = [],
        lastUpdated: Date = Date(),
        daemonVersion: String = "1.0.0",
        dailyResetHour: Int = 5,
        dailyResetMinute: Int = 0,
        commitmentDelay: Int = 0
    ) {
        self.blocklists = blocklists
        self.independentTriggers = independentTriggers
        self.activeBlocks = activeBlocks
        self.visitRecords = visitRecords
        self.lastUpdated = lastUpdated
        self.daemonVersion = daemonVersion
        self.dailyResetHour = dailyResetHour
        self.dailyResetMinute = dailyResetMinute
        self.commitmentDelay = commitmentDelay
        pendingChanges = []
        emergencyUnlockEnabled = false
        emergencyUnlockWait = EmergencyUnlock.defaultWait
        emergencyUnlocks = []
        releases = []
        preventsAppDeletion = true
        allowlistsEnabled = false
        clockOffset = 0
        listsWithDeviceApps = []
    }

    public func hasContent(_ list: BlocklistConfig) -> Bool {
        list.hasContent || listsWithDeviceApps.contains(list.id)
    }

    public func hasHeldBlock(at now: Date) -> Bool {
        activeBlocks.contains { $0.isHeld(at: now) }
    }

    /// iPhone only. Deleting Willpower would end every block, and iOS can only protect all apps or none.
    public func mustKeepApps(at now: Date) -> Bool {
        hasHeldBlock(at: now) || (commitmentDelay > 0 && preventsAppDeletion)
    }

    /// iPhone only. While iOS sets the time zone itself, schedules can follow a new one at once.
    public func mustKeepTimeAutomatic(at now: Date) -> Bool {
        hasHeldBlock(at: now) || commitmentDelay > 0
            || blocklists.contains { hasContent($0) && $0.triggers.contains { $0.isEnabled && $0.type == .scheduleBased } }
    }
}

public enum DaemonCommand: Codable, Sendable {
    /// `isLocalOnly` is optional so that commands from 1.x still decode.
    case activateBlocklist(blocklistId: UUID, trigger: TriggerConfig?, isLocked: Bool, isLocalOnly: Bool? = nil)
    case extendBlock(blocklistId: UUID, until: Date)
    /// Deactivate a blocklist (will fail if locked and not expired)
    case deactivateBlocklist(blocklistId: UUID)
    case updateBlocklists([BlocklistConfig])
    case updateIndependentTriggers([IndependentTrigger])
    case deleteIndependentTrigger(triggerId: UUID)
    case reportVisit(patternId: UUID, url: String)
    case updateDailyResetTime(hour: Int, minute: Int)
    case updateCommitmentDelay(seconds: Int)
    case setEmergencyUnlockEnabled(isEnabled: Bool)
    case setEmergencyUnlockWait(seconds: Int)
    case requestEmergencyUnlock(blockId: UUID)
    case confirmEmergencyUnlock(blockId: UUID)
    case cancelEmergencyUnlock
    /// Apply an emergency unlock that was confirmed on another of the user's devices.
    case adoptUnlock(BlockRelease)
    case setAppDeletionPrevented(isPrevented: Bool)
    /// Only decides whether the apps offer to create allowlists. Existing ones keep working.
    case setAllowlistsEnabled(isEnabled: Bool)
    /// Start or extend a block that began on another of the user's devices.
    case adoptBlock(ActiveBlock)
}

public struct CommandWrapper: Codable, Sendable, Identifiable {
    public let id: UUID
    public let command: DaemonCommand
    public let timestamp: Date

    public init(id: UUID = UUID(), command: DaemonCommand, timestamp: Date = Date()) {
        self.id = id
        self.command = command
        self.timestamp = timestamp
    }

    /// Whether the command waited too long to still be what the user wants. `now` is the system clock, which the app
    /// stamps commands with. After the clock goes back, an old command can carry a time in the future, so that is stale too.
    public func isStale(now: Date) -> Bool {
        abs(now.timeIntervalSince(timestamp)) > 30
    }
}
