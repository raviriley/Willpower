import Foundation

/// A saved list or trigger being edited. Nothing in it counts until the user saves it.
public struct EditDraft<Value: Equatable & Sendable>: Sendable {
    public let original: Value
    public var edited: Value

    public init(_ value: Value) {
        original = value
        edited = value
    }

    public var hasChanges: Bool { edited != original }

    private func copy<Field: Equatable>(_ field: WritableKeyPath<Value, Field>, to current: inout Value) {
        if edited[keyPath: field] != original[keyPath: field] { current[keyPath: field] = edited[keyPath: field] }
    }

    private func copyItems<Item: Hashable>(_ field: WritableKeyPath<Value, [Item]>, to current: inout Value) {
        let removed = Set(original[keyPath: field]).subtracting(edited[keyPath: field])
        let known = Set(original[keyPath: field]).union(current[keyPath: field])
        current[keyPath: field].removeAll(where: removed.contains)
        current[keyPath: field] += edited[keyPath: field].filter { !known.contains($0) }
    }
}

extension EditDraft where Value == BlocklistConfig {
    /// The edits put into `current`, which another device may have changed since the user began. Schedules have their own editor.
    public func applied(to current: BlocklistConfig) -> BlocklistConfig {
        var result = current
        copy(\.name, to: &result)
        copyItems(\.domains, to: &result)
        copyItems(\.apps, to: &result)
        copyItems(\.keywords, to: &result)
        copy(\.blocksAdultContent, to: &result)
        copy(\.isStrict, to: &result)
        return result
    }
}

extension EditDraft where Value == IndependentTrigger {
    /// The edits put into `current`, which another device may have changed since the user began.
    public func applied(to current: IndependentTrigger) -> IndependentTrigger {
        var result = current
        copy(\.name, to: &result)
        copyItems(\.urlPatterns, to: &result)
        copy(\.maxVisits, to: &result)
        copy(\.blockDurationSeconds, to: &result)
        return result
    }
}

/// What the user cannot take back until a lock ends.
public struct LockedEdit: Sendable, Equatable {
    /// The names of what gets blocked.
    public var items: [String]
    public var end: Date
}

extension WillpowerState {
    /// What saving `list` would block now and keep blocked. Nil when it blocks nothing more, or when the user could end the
    /// block or undo the edit at any time.
    public func lockedEdit(saving list: BlocklistConfig, now: Date, calendar: Calendar = .current) -> LockedEdit? {
        let block = activeBlocks.first { $0.blocklistId == list.id && $0.isRunning(at: now) }
        let items = list.newlyBlocked(during: block)
        guard !items.isEmpty else { return nil }

        var end = now
        if let block, block.isHeld(at: now) {
            guard let blockEnd = block.expiresAt else { return nil }
            end = blockEnd
        }
        // A schedule that is on locks the list again as soon as the block ends.
        if !releases.contains(where: { $0.listId == list.id }) {
            end = (blocklists.first { $0.id == list.id } ?? list).scheduledLockEnd(from: end, calendar: calendar)
        }
        return end > now ? LockedEdit(items: items, end: end) : nil
    }

    /// Today's visits, if they start a block as soon as the user saves `trigger`. With Commitment on, a pattern the user removed
    /// still counts while a lower limit applies at once.
    public func visitsStartingBlock(saving trigger: IndependentTrigger) -> Int? {
        let current = commitmentDelay > 0 ? independentTriggers.first { $0.id == trigger.id } : nil
        let enforced = current.map { Commitment.tightened($0, trigger) } ?? trigger
        let visits = enforced.visits(in: visitRecords)
        return enforced.isEnabled && visits >= enforced.maxVisits ? visits : nil
    }
}

extension IndependentTrigger {
    public func visits(in records: [VisitRecord]) -> Int {
        let patterns = Set(urlPatterns.map(\.id))
        return records.filter { patterns.contains($0.patternId) }.reduce(0) { $0 + $1.visitCount }
    }
}

extension BlocklistConfig {
    fileprivate func newlyBlocked(during block: ActiveBlock?) -> [String] {
        switch mode {
        case .block:
            let apps = apps.filter { app in block?.apps.contains { $0.id == app.id } != true }
            return domains.filter { block?.domains.contains($0) != true } + apps.map(\.name)
                + keywords.filter { block?.keywords.contains($0) != true }
                + (blocksAdultContent && block?.blocksAdultContent != true ? ["adult websites"] : [])
        case .allow:
            // Without Strict Mode, the user can add a website back during the block.
            guard let block, isStrict || !block.allowsAdditions else { return [] }
            return block.domains.filter { !domains.contains($0) }
        }
    }
}
