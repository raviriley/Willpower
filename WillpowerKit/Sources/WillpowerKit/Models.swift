import Foundation

/// Whether a blocklist operates as a blocklist (block listed domains) or allow list (allow only listed domains)
public enum BlocklistMode: String, Codable, Sendable, Hashable {
    case block
    case allow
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
            self.startHour = startHour
            self.startMinute = startMinute
            self.endHour = endHour
            self.endMinute = endMinute
            self.weekdays = weekdays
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
    public var mode: BlocklistMode
    public var allowsAdditionsDuringBlock: Bool
    public var triggers: [TriggerConfig]
    public var isActive: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        domains: [String],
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
        mode = try container.decodeIfPresent(BlocklistMode.self, forKey: .mode) ?? .block
        allowsAdditionsDuringBlock = try container.decodeIfPresent(Bool.self, forKey: .allowsAdditionsDuringBlock) ?? true
        triggers = try container.decode([TriggerConfig].self, forKey: .triggers)
        isActive = try container.decode(Bool.self, forKey: .isActive)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }
}

public struct ActiveBlock: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var blocklistId: UUID
    /// Independent trigger that started this block; nil for older state or other activation paths.
    public var triggerId: UUID?
    /// Domains being blocked or allowed (snapshot at activation time)
    public var domains: [String]
    public var mode: BlocklistMode
    /// Allowlist addition policy captured when the block starts.
    public var allowsAdditions: Bool
    public var startedAt: Date
    /// When the block expires (nil = indefinite, e.g., schedule-based)
    public var expiresAt: Date?
    public var reason: BlockReason
    /// If true, block cannot be deactivated until expiration
    public var isLocked: Bool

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
        mode: BlocklistMode,
        allowsAdditions: Bool = true,
        startedAt: Date = Date(),
        expiresAt: Date?,
        reason: BlockReason,
        isLocked: Bool = true,
        triggerId: UUID? = nil
    ) {
        self.id = id
        self.blocklistId = blocklistId
        self.triggerId = triggerId
        self.domains = domains
        self.mode = mode
        self.allowsAdditions = allowsAdditions
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.reason = reason
        self.isLocked = isLocked
    }

    public init(list: BlocklistConfig, reason: BlockReason, startedAt: Date, expiresAt: Date?, isLocked: Bool, triggerId: UUID? = nil) {
        self.init(blocklistId: list.id, domains: list.domains, mode: list.mode,
                  allowsAdditions: list.allowsAdditionsDuringBlock, startedAt: startedAt, expiresAt: expiresAt, reason: reason, isLocked: isLocked, triggerId: triggerId)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        blocklistId = try container.decode(UUID.self, forKey: .blocklistId)
        triggerId = try container.decodeIfPresent(UUID.self, forKey: .triggerId)
        domains = try container.decode([String].self, forKey: .domains)
        mode = try container.decodeIfPresent(BlocklistMode.self, forKey: .mode) ?? .block
        allowsAdditions = try container.decodeIfPresent(Bool.self, forKey: .allowsAdditions) ?? true
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
        reason = try container.decode(BlockReason.self, forKey: .reason)
        isLocked = try container.decode(Bool.self, forKey: .isLocked)
    }

    public var isExpired: Bool { isExpired(at: Date()) }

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

public struct WillpowerState: Codable, Sendable {
    public var blocklists: [BlocklistConfig]
    public var independentTriggers: [IndependentTrigger]
    public var activeBlocks: [ActiveBlock]
    public var visitRecords: [VisitRecord]
    public var lastUpdated: Date
    public var daemonVersion: String
    public var dailyResetHour: Int
    public var dailyResetMinute: Int

    private enum CodingKeys: String, CodingKey {
        case blocklists, independentTriggers, activeBlocks, visitRecords
        case lastUpdated, daemonVersion, dailyResetHour, dailyResetMinute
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
        dailyResetMinute: Int = 0
    ) {
        self.blocklists = blocklists
        self.independentTriggers = independentTriggers
        self.activeBlocks = activeBlocks
        self.visitRecords = visitRecords
        self.lastUpdated = lastUpdated
        self.daemonVersion = daemonVersion
        self.dailyResetHour = dailyResetHour
        self.dailyResetMinute = dailyResetMinute
    }

    public var hasActiveAllowList: Bool {
        activeBlocks.contains { !$0.isExpired && $0.mode == .allow }
    }
}

public enum DaemonCommand: Codable, Sendable {
    case activateBlocklist(blocklistId: UUID, trigger: TriggerConfig?, isLocked: Bool)
    case extendBlock(blocklistId: UUID, until: Date)
    /// Deactivate a blocklist (will fail if locked and not expired)
    case deactivateBlocklist(blocklistId: UUID)
    case updateBlocklists([BlocklistConfig])
    case updateIndependentTriggers([IndependentTrigger])
    case deleteIndependentTrigger(triggerId: UUID)
    case reportVisit(patternId: UUID, url: String)
    case updateDailyResetTime(hour: Int, minute: Int)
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
}
