import Foundation

public enum BlockTransition: Sendable, Equatable {
    case started(ActiveBlock)
    case ended(ActiveBlock)
}

public enum BlockTransitions {
    public static func changes(from old: [ActiveBlock]?, to new: [ActiveBlock], now: Date) -> [BlockTransition] {
        guard let old else { return [] }
        return changes(from: old, to: new, now: now)
    }

    public static func changes(from old: [ActiveBlock], to new: [ActiveBlock], now: Date) -> [BlockTransition] {
        let oldIDs = Set(old.map(\.id))
        let liveNew = new.filter { !$0.isExpired(at: now) }
        let newIDs = Set(liveNew.map(\.id))
        let starts = liveNew.filter {
            !oldIDs.contains($0.id) &&
                ($0.reason == .scheduleBasedTrigger || $0.reason == .visitCountTrigger)
        }.map(BlockTransition.started)
        let ends = old.filter {
            guard !newIDs.contains($0.id), let expiresAt = $0.expiresAt else { return false }
            return expiresAt <= now.addingTimeInterval(3)
        }.map(BlockTransition.ended)
        return starts + ends
    }
}
