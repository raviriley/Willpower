import Foundation

/// A choice of apps that only this device understands, such as Screen Time tokens.
public protocol DeviceAppSelection: Codable, Equatable {
    init()
    var isEmpty: Bool { get }
    func union(_ other: Self) -> Self
    func covers(_ other: Self) -> Bool
}

/// The device's own apps per blocklist, under the same rules as the rest of a list: additions apply at once,
/// removals wait for the commitment period, and a running block never loses an app.
public struct DeviceAppRules<Selection: DeviceAppSelection>: Codable, Equatable {
    public struct Pending: Codable, Equatable {
        public var desired: Selection
        public var requestedAt: Date
        public var appliesAt: Date
    }

    public private(set) var lists: [UUID: Selection] = [:]
    public private(set) var pending: [UUID: Pending] = [:]
    /// What each running block holds, by block.
    public private(set) var blocks: [UUID: Selection] = [:]

    public init() {}

    /// What the user picked last.
    public func desired(for listId: UUID) -> Selection {
        pending[listId]?.desired ?? lists[listId] ?? Selection()
    }

    public mutating func set(_ desired: Selection, for listId: UUID, commitmentDelay: Int, now: Date) {
        let current = lists[listId] ?? Selection()
        guard commitmentDelay > 0, !desired.covers(current) else {
            lists[listId] = desired
            pending[listId] = nil
            return
        }
        lists[listId] = current.union(desired)
        // Picking more while a removal waits must not restart the wait. Removing more must.
        let keepsTime = pending[listId].map { desired.covers($0.desired) } ?? false
        if keepsTime {
            pending[listId]?.desired = desired
        } else {
            pending[listId] = Pending(desired: desired, requestedAt: now, appliesAt: now.addingTimeInterval(TimeInterval(commitmentDelay)))
        }
    }

    /// Call when `WillpowerState.advanceClock` corrects the time, so a removal that waits keeps its full wait.
    public mutating func apply(_ correction: ClockCorrection) {
        pending = pending.mapValues {
            Pending(desired: $0.desired, requestedAt: correction.shift($0.requestedAt, from: $0.requestedAt),
                    appliesAt: correction.shift($0.appliesAt, from: $0.requestedAt))
        }
    }

    /// Drops the waiting removal and keeps what is in force.
    public mutating func undo(_ listId: UUID) {
        pending[listId] = nil
    }

    /// Call after every change to `state`, before the next one, so a block that just started picks up its apps.
    public mutating func update(for state: WillpowerState, now: Date) {
        for (listId, change) in pending where change.appliesAt <= now {
            lists[listId] = change.desired
            pending[listId] = nil
        }
        let known = Set(state.blocklists.map(\.id))
        lists = lists.filter { known.contains($0.key) && !$0.value.isEmpty }
        pending = pending.filter { known.contains($0.key) }

        var held: [UUID: Selection] = [:]
        for block in state.activeBlocks where block.isRunning(at: now) && block.mode == .block {
            let selection = (blocks[block.id] ?? Selection()).union(lists[block.blocklistId] ?? Selection())
            if !selection.isEmpty { held[block.id] = selection }
        }
        blocks = held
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
