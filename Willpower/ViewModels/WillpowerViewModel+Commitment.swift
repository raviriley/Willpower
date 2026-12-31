import Foundation
import WillpowerKit

/// Waiting changes and the emergency unlock. The daemon decides both; the app shows them and sends requests.
extension WillpowerViewModel: EmergencyUnlocking {
    func pendingChange(forList id: UUID) -> PendingChange? {
        pendingChanges.first { if case .list(id, _) = $0.target { true } else { false } }
    }

    func pendingChange(forTrigger id: UUID) -> PendingChange? {
        pendingChanges.first { if case .trigger(id, _) = $0.target { true } else { false } }
    }

    /// Deleted lists that keep blocking until the wait is over.
    func pendingDeletions(of mode: BlocklistMode) -> [PendingChange] {
        pendingChanges.filter { change in
            guard case .list(let id, nil) = change.target else { return false }
            return daemonState.blocklists.contains { $0.id == id && $0.mode == mode }
        }
    }

    var pendingTriggerDeletions: [PendingChange] {
        pendingChanges.filter { if case .trigger(_, nil) = $0.target { true } else { false } }
    }

    /// Goes back to the rules still in force. Undoing only tightens, so it takes effect at once.
    func undo(_ change: PendingChange) {
        switch change.target {
        case .list(let id, _):
            guard canChangeConfiguration(), var list = daemonState.blocklists.first(where: { $0.id == id }) else { return }
            list.isActive = false
            list.updatedAt = Date()
            if let index = blocklists.firstIndex(where: { $0.id == id }) {
                blocklists[index] = list
            } else {
                blocklists.append(list)
            }
            saveLocalState()
            syncBlocklistsToIPC()
        case .trigger(let id, _):
            guard canChangeConfiguration(), var trigger = daemonState.independentTriggers.first(where: { $0.id == id }) else { return }
            trigger.updatedAt = Date()
            if let index = independentTriggers.firstIndex(where: { $0.id == id }) {
                independentTriggers[index] = trigger
            } else {
                independentTriggers.append(trigger)
            }
            saveLocalState()
            syncTriggersToIPC()
        case .dailyReset:
            updateDailyResetTime(hour: daemonState.dailyResetHour, minute: daemonState.dailyResetMinute)
        case .commitmentDelay:
            setCommitmentDelay(commitmentDelay)
        case .emergencyUnlock:
            setEmergencyUnlockEnabled(false)
        case .emergencyUnlockWait:
            setEmergencyUnlockWait(emergencyUnlockWait)
        case .appDeletion:
            // Only an iPhone has this setting.
            break
        }
        hidePendingChange(change)
    }

    // MARK: Emergency unlock

    func requestEmergencyUnlock(of block: ActiveBlock) {
        _ = sendCommand(.requestEmergencyUnlock(blockId: block.id))
    }

    func confirmEmergencyUnlock(of block: ActiveBlock) {
        _ = sendCommand(.confirmEmergencyUnlock(blockId: block.id))
    }

    func cancelEmergencyUnlock() {
        _ = sendCommand(.cancelEmergencyUnlock)
    }
}
