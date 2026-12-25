import Foundation

/// The slow, scarce way to end a locked block: ask, wait half an hour with the block still on, then
/// confirm within ten minutes. A request nobody confirms costs nothing. One unlock works per week.
public enum EmergencyUnlock {
    public static let wait: TimeInterval = 1_800
    public static let confirmationWindow: TimeInterval = 600
    public static let interval: TimeInterval = 604_800
    /// The longest a schedule stays quiet after an unlock. Otherwise extending a block first would switch it off for weeks.
    static let longestRelease: TimeInterval = 86_400

    public enum Availability: Equatable, Sendable {
        case available
        case turnedOff
        case usedUntil(Date)
    }

    public static func availability(in state: WillpowerState, now: Date) -> Availability {
        guard state.emergencyUnlockEnabled else { return .turnedOff }
        if let last = state.emergencyUnlocks.max(), now < last.addingTimeInterval(interval) {
            return .usedUntil(last.addingTimeInterval(interval))
        }
        return .available
    }

    static func request(_ blockId: UUID, state: inout WillpowerState, now: Date) {
        guard availability(in: state, now: now) == .available,
              state.emergencyRequest?.blockId != blockId,
              state.activeBlocks.contains(where: { $0.id == blockId && $0.isHeld(at: now) }) else { return }
        let opensAt = now.addingTimeInterval(wait)
        state.emergencyRequest = EmergencyRequest(blockId: blockId, requestedAt: now, opensAt: opensAt,
                                                  closesAt: opensAt.addingTimeInterval(confirmationWindow))
    }

    static func confirm(_ blockId: UUID, state: inout WillpowerState, now: Date) {
        guard availability(in: state, now: now) == .available,
              let request = state.emergencyRequest, request.blockId == blockId,
              now >= request.opensAt, now < request.closesAt,
              let block = state.activeBlocks.first(where: { $0.id == blockId }) else { return }
        state.activeBlocks.removeAll { $0.id == blockId }
        if let index = state.blocklists.firstIndex(where: { $0.id == block.blocklistId }) {
            state.blocklists[index].isActive = false
        }
        if let until = block.expiresAt, until > now {
            state.releases.append(BlockRelease(blockId: blockId, listId: block.blocklistId, releasedAt: now,
                                               until: min(until, now.addingTimeInterval(longestRelease))))
        }
        state.emergencyRequest = nil
        state.emergencyUnlocks = [now]
        state.lastUpdated = now
    }

    static func removeStaleEntries(from state: inout WillpowerState, now: Date) {
        state.releases.removeAll { $0.until <= now }
        guard let request = state.emergencyRequest else { return }
        let blockIsRunning = state.activeBlocks.contains { $0.id == request.blockId && $0.isRunning(at: now) }
        if now >= request.closesAt || !blockIsRunning { state.emergencyRequest = nil }
    }
}
