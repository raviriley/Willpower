import Foundation

/// The slow, scarce way to end a locked block: ask, wait with the block still on, then confirm within ten
/// minutes. The user picks the wait in Settings. A request nobody confirms costs nothing. One unlock works per week, and with
/// sync on, it ends the block on every device and counts for all of them.
public enum EmergencyUnlock {
    public static let defaultWait = 1_800
    /// The waits the menu offers, in seconds.
    public static let waitChoices = [0, 300, 600, 900, 1_800, 3_600]
    public static let waitRange = 0...86_400
    public static let confirmationWindow: TimeInterval = 600
    public static let interval: TimeInterval = 604_800
    /// The longest a schedule stays quiet after an unlock. Otherwise extending a block first would switch it off for weeks.
    static let longestRelease: TimeInterval = 86_400

    public enum Availability: Equatable, Sendable {
        case available
        case turnedOff
        case usedUntil(Date)
    }

    static func clampedWait(_ seconds: Int) -> Int {
        min(max(seconds, waitRange.lowerBound), waitRange.upperBound)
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
        let opensAt = now.addingTimeInterval(TimeInterval(state.emergencyUnlockWait))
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
                                               until: min(until, now.addingTimeInterval(longestRelease)),
                                               isLocalOnly: block.isLocalOnly,
                                               waited: Int(now.timeIntervalSince(request.requestedAt).rounded())))
        }
        state.emergencyRequest = nil
        state.emergencyUnlocks = [now]
        state.lastUpdated = now
    }

    /// True when the unlock still counts and this device has not heard of it. The daemon saves whole seconds.
    static func isNews(_ release: BlockRelease, to state: WillpowerState, now: Date) -> Bool {
        now < release.releasedAt.addingTimeInterval(interval) && !state.emergencyUnlocks.contains { abs($0.timeIntervalSince(release.releasedAt)) < 1 }
            && !state.releases.contains { $0.blockId == release.blockId }
    }

    /// Applies an unlock confirmed on another device. A device where the exit is off counts it but keeps its
    /// blocks, or turning the exit on elsewhere would be a way around that. So does a device with a longer wait
    /// than the user sat out. So does one that already counted an unlock this week, or keeping one device offline
    /// would give the user a second one.
    static func adopt(_ release: BlockRelease, state: inout WillpowerState, now: Date) {
        guard isNews(release, to: state, now: now) else { return }
        let isAvailable = availability(in: state, now: now) == .available && (release.waited ?? defaultWait) >= state.emergencyUnlockWait
        state.emergencyUnlocks.removeAll { $0.addingTimeInterval(interval) <= now }
        state.emergencyUnlocks.append(release.releasedAt)
        state.emergencyRequest = nil
        state.lastUpdated = now
        guard isAvailable, release.isLocalOnly != true else { return }

        // A block limited to this device was a separate decision.
        state.activeBlocks.removeAll { $0.id == release.blockId || (!$0.isLocalOnly && release.covers($0)) }
        if !state.activeBlocks.contains(where: { $0.blocklistId == release.listId }),
           let index = state.blocklists.firstIndex(where: { $0.id == release.listId }) {
            state.blocklists[index].isActive = false
        }
        guard release.until > now else { return }
        var release = release
        release.until = min(release.until, now.addingTimeInterval(longestRelease))
        state.releases.append(release)
    }

    static func removeStaleEntries(from state: inout WillpowerState, now: Date) {
        state.releases.removeAll { $0.until <= now }
        guard let request = state.emergencyRequest else { return }
        let blockIsRunning = state.activeBlocks.contains { $0.id == request.blockId && $0.isRunning(at: now) }
        if now >= request.closesAt || !blockIsRunning { state.emergencyRequest = nil }
    }
}
