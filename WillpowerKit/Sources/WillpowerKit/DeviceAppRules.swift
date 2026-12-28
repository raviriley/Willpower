import Foundation

/// A choice of apps that only this device understands, such as Screen Time tokens.
public protocol DeviceAppSelection: Codable, Equatable {
    init()
    var isEmpty: Bool { get }
    func union(_ other: Self) -> Self
    func subtracting(_ other: Self) -> Self
    func covers(_ other: Self) -> Bool
}

/// The device's own apps per blocklist and per website, under the same rules as the rest of a list: additions apply at once,
/// removals wait for the commitment period, and a running block never loses an app.
public struct DeviceAppRules<Selection: DeviceAppSelection>: Codable, Equatable {
    public struct Pending: Codable, Equatable {
        public var desired: Selection
        public var requestedAt: Date
        public var appliesAt: Date
    }

    public private(set) var lists: [UUID: Selection] = [:]
    public private(set) var pending: [UUID: Pending] = [:]
    /// The apps of a website, by `SiteApp.site`. Every block that covers the website holds them too, also one that belongs to
    /// no list here, such as a block that a visit trigger on a Mac started.
    public private(set) var sites: [String: Selection] = [:]
    public private(set) var pendingSites: [String: Pending] = [:]
    /// What each running block holds, by block.
    public private(set) var blocks: [UUID: Selection] = [:]

    public init() {}

    /// Files from before `sites` lack those keys.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lists = try container.decode([UUID: Selection].self, forKey: .lists)
        pending = try container.decode([UUID: Pending].self, forKey: .pending)
        sites = try container.decodeIfPresent([String: Selection].self, forKey: .sites) ?? [:]
        pendingSites = try container.decodeIfPresent([String: Pending].self, forKey: .pendingSites) ?? [:]
        blocks = try container.decode([UUID: Selection].self, forKey: .blocks)
    }

    /// What the user picked last.
    public func desired(for listId: UUID) -> Selection {
        pending[listId]?.desired ?? lists[listId] ?? Selection()
    }

    public func desired(forSite site: String) -> Selection {
        pendingSites[site]?.desired ?? sites[site] ?? Selection()
    }

    /// The apps that come along when a block covers `domains`, as the user picked them last.
    public func desiredApps(blockedWith domains: [String]) -> Selection {
        Self.apps(in: sites.merging(pendingSites.mapValues(\.desired)) { $1 }, blockedWith: domains)
    }

    /// When the waiting removals apply.
    public var waitingTimes: [Date] { pending.values.map(\.appliesAt) + pendingSites.values.map(\.appliesAt) }

    public mutating func set(_ desired: Selection, for listId: UUID, commitmentDelay: Int, now: Date) {
        Self.set(desired, for: listId, in: &lists, pending: &pending, commitmentDelay: commitmentDelay, now: now)
    }

    public mutating func set(_ desired: Selection, forSite site: String, commitmentDelay: Int, now: Date) {
        Self.set(desired, for: site, in: &sites, pending: &pendingSites, commitmentDelay: commitmentDelay, now: now)
    }

    private static func set<Key>(_ desired: Selection, for key: Key, in current: inout [Key: Selection], pending: inout [Key: Pending],
                                 commitmentDelay: Int, now: Date) {
        let inForce = current[key] ?? Selection()
        guard commitmentDelay > 0, !desired.covers(inForce) else {
            current[key] = desired
            pending[key] = nil
            return
        }
        current[key] = inForce.union(desired)
        // Picking more while a removal waits must not restart the wait. Removing more must.
        let keepsTime = pending[key].map { desired.covers($0.desired) } ?? false
        if keepsTime {
            pending[key]?.desired = desired
        } else {
            pending[key] = Pending(desired: desired, requestedAt: now, appliesAt: now.addingTimeInterval(TimeInterval(commitmentDelay)))
        }
    }

    /// Call when `WillpowerState.advanceClock` corrects the time, so a removal that waits keeps its full wait.
    public mutating func apply(_ correction: ClockCorrection) {
        func shift(_ change: Pending) -> Pending {
            Pending(desired: change.desired, requestedAt: correction.shift(change.requestedAt, from: change.requestedAt),
                    appliesAt: correction.shift(change.appliesAt, from: change.requestedAt))
        }
        pending = pending.mapValues(shift)
        pendingSites = pendingSites.mapValues(shift)
    }

    /// Drops the waiting removal and keeps what is in force.
    public mutating func undo(_ listId: UUID) {
        pending[listId] = nil
    }

    public mutating func undo(site: String) {
        pendingSites[site] = nil
    }

    /// Call after every change to `state`, before the next one, so a block that just started picks up its apps.
    public mutating func update(for state: WillpowerState, now: Date) {
        Self.applyDueChanges(to: &lists, pending: &pending, now: now)
        Self.applyDueChanges(to: &sites, pending: &pendingSites, now: now)
        let known = Set(state.blocklists.map(\.id))
        lists = lists.filter { known.contains($0.key) && !$0.value.isEmpty }
        pending = pending.filter { known.contains($0.key) }
        // These stay without a list, because the next block of the website may come from another device.
        sites = sites.filter { !$0.value.isEmpty }

        var held: [UUID: Selection] = [:]
        for block in state.activeBlocks where block.isRunning(at: now) && block.mode == .block {
            let selection = (blocks[block.id] ?? Selection())
                .union(lists[block.blocklistId] ?? Selection())
                .union(Self.apps(in: sites, blockedWith: block.domains))
            if !selection.isEmpty { held[block.id] = selection }
        }
        blocks = held
    }

    private static func applyDueChanges<Key>(to current: inout [Key: Selection], pending: inout [Key: Pending], now: Date) {
        for (key, change) in pending where change.appliesAt <= now {
            current[key] = change.desired
            pending[key] = nil
        }
    }

    private static func apps(in sites: [String: Selection], blockedWith domains: [String]) -> Selection {
        guard !sites.isEmpty else { return Selection() }
        let blocked = Set(domains.compactMap { DomainParser.hostName($0) }.flatMap(SiteCatalog.sites(blocking:)))
        return sites.filter { site, _ in blocked.contains { SiteCatalog.matches(site, site: $0) } }
            .values.reduce(Selection()) { $0.union($1) }
    }

    /// Everything the running blocks cover.
    public var enforced: Selection {
        blocks.values.reduce(Selection()) { $0.union($1) }
    }
}

extension Set where Element: Encodable {
    /// The same order for the same items. A `Set` picks its own order, and picks a new one each time it is loaded.
    public var inStableOrder: [Element] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return map { (item: $0, key: (try? encoder.encode($0)) ?? Data()) }
            .sorted { $0.key.lexicographicallyPrecedes($1.key) }
            .map(\.item)
    }
}

extension DaemonCore {
    /// The lists the user asked for last, including changes that still wait.
    public static func desiredLists(in state: WillpowerState) -> [BlocklistConfig] {
        state.blocklists.compactMap { list in
            for change in state.pendingChanges {
                if case .list(list.id, let desired) = change.target { return desired }
            }
            return list
        }
    }
}
