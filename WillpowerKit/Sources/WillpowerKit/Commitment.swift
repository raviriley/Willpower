import Foundation

/// The waiting period for changes that weaken the setup.
///
/// A change that only tightens applies at once. A change that weakens anything is split: its tighter
/// parts apply at once and the rest waits in `WillpowerState.pendingChanges`. The app shows what you
/// asked for, and the daemon enforces the stricter of the old and new rules until the wait is over.
public enum Commitment {
    /// The waits the menu offers, in seconds. Zero turns Commitment off.
    public static let choices = [0, 3_600, 21_600, 86_400, 259_200, 604_800]
    /// What the user can enter. The limit keeps a typing mistake from locking the setup for good.
    public static let customRange = 3_600...31_536_000

    /// The settings the user asked for last, including changes that still wait.
    public static func requestedSettings(in state: WillpowerState) -> SyncedSettings {
        var settings = SyncedSettings(dailyResetHour: state.dailyResetHour, dailyResetMinute: state.dailyResetMinute,
                                      commitmentDelay: state.commitmentDelay, emergencyUnlockEnabled: state.emergencyUnlockEnabled,
                                      emergencyUnlockWait: requestedEmergencyUnlockWait(in: state), allowlistsEnabled: state.allowlistsEnabled)
        for change in state.pendingChanges {
            switch change.target {
            case .list, .trigger: break
            case .dailyReset(let hour, let minute): (settings.dailyResetHour, settings.dailyResetMinute) = (hour, minute)
            case .commitmentDelay(let seconds): settings.commitmentDelay = seconds
            case .emergencyUnlock: settings.emergencyUnlockEnabled = true
            case .emergencyUnlockWait, .appDeletion: break
            }
        }
        return settings
    }

    public static func requestedEmergencyUnlockWait(in state: WillpowerState) -> Int {
        for change in state.pendingChanges {
            if case .emergencyUnlockWait(let seconds) = change.target { return seconds }
        }
        return state.emergencyUnlockWait
    }

    /// What the user asked for last. Not part of the synced settings, because it is about one device.
    public static func requestedAppDeletionPrevention(in state: WillpowerState) -> Bool {
        state.preventsAppDeletion && !state.pendingChanges.contains { $0.target == .appDeletion }
    }

    // MARK: Stricter-of-both rules

    /// The rules to enforce while `new` replaces `old`. Equal to `new` when nothing gets weaker.
    static func tightened(_ old: BlocklistConfig, _ new: BlocklistConfig?) -> BlocklistConfig {
        guard var result = new, result.mode == old.mode else { return old }
        switch old.mode {
        case .block:
            result.domains += old.domains.filter { !result.domains.contains($0) }
            let appIDs = Set(result.apps.map(\.id))
            result.apps += old.apps.filter { !appIDs.contains($0.id) }
            result.keywords += old.keywords.filter { !result.keywords.contains($0) }
            result.blocksAdultContent = result.blocksAdultContent || old.blocksAdultContent
        case .allow:
            result.domains.removeAll { !old.domains.contains($0) }
            // An allowlist with no sites never starts, so emptying one weakens it.
            if result.domains.isEmpty { result.domains = old.domains }
            result.allowsAdditionsDuringBlock = result.allowsAdditionsDuringBlock && old.allowsAdditionsDuringBlock
        }
        for trigger in old.triggers where trigger.isEnabled && trigger.type == .scheduleBased {
            guard let oldSchedule = trigger.scheduleBased else { continue }
            guard let index = result.triggers.firstIndex(where: { $0.id == trigger.id }) else {
                result.triggers.append(trigger)
                continue
            }
            let newWindows = result.triggers[index].isEnabled ? result.triggers[index].scheduleBased?.windows ?? [] : []
            guard !covers(newWindows, oldSchedule.windows) else { continue }
            result.triggers[index] = trigger
            result.triggers[index].scheduleBased = ScheduleBasedTrigger(
                windows: newWindows + oldSchedule.windows.filter { !newWindows.contains($0) }
            )
        }
        return result
    }

    static func tightened(_ old: IndependentTrigger, _ new: IndependentTrigger?) -> IndependentTrigger {
        guard old.isEnabled else { return new ?? old }
        guard var result = new else { return old }
        result.isEnabled = true
        result.maxVisits = min(old.maxVisits, result.maxVisits)
        result.blockDurationSeconds = max(old.blockDurationSeconds, result.blockDurationSeconds)
        for pattern in old.urlPatterns where !result.urlPatterns.contains(pattern) {
            result.urlPatterns.removeAll { $0.id == pattern.id }
            result.urlPatterns.append(pattern)
        }
        return result
    }

    /// True when every minute of the week in `old` is also in `new`.
    static func covers(_ new: [ScheduleBasedTrigger.ScheduleWindow], _ old: [ScheduleBasedTrigger.ScheduleWindow]) -> Bool {
        minutesOfWeek(old).isSubset(of: minutesOfWeek(new))
    }

    private static func minutesOfWeek(_ windows: [ScheduleBasedTrigger.ScheduleWindow]) -> Set<Int> {
        var minutes = Set<Int>()
        for window in windows {
            let start = window.startHour * 60 + window.startMinute
            let end = window.endHour * 60 + window.endMinute
            guard start != end else { continue }
            let length = end > start ? end - start : end + 1_440 - start
            for weekday in window.weekdays {
                let first = (weekday - 1) * 1_440 + start
                for minute in first..<(first + length) { minutes.insert(minute % 10_080) }
            }
        }
        return minutes
    }

    // MARK: Submitting changes

    /// Returns the lists to enforce now and records what has to wait.
    static func submit(_ desired: [BlocklistConfig], to state: inout WillpowerState, now: Date) -> [BlocklistConfig] {
        state.pendingChanges.removeAll { if case .list = $0.target { state.commitmentDelay == 0 } else { false } }
        guard state.commitmentDelay > 0 else { return desired }
        var effective: [BlocklistConfig] = []
        for list in desired {
            guard let current = state.blocklists.first(where: { $0.id == list.id }) else {
                effective.append(list)
                continue
            }
            let enforced = tightened(current, list)
            effective.append(enforced)
            record(.list(listId: list.id, desired: list), waits: !enforced.hasSameRules(as: list), state: &state, now: now) { earlier in
                guard case .list(_, let earlier?) = earlier else { return true }
                return tightened(earlier, list).hasSameRules(as: list)
            }
        }
        let kept = Set(desired.map(\.id))
        for list in state.blocklists where !kept.contains(list.id) {
            guard state.hasContent(list) else { continue }
            effective.append(list)
            record(.list(listId: list.id, desired: nil), waits: true, state: &state, now: now) { earlier in
                if case .list(_, nil) = earlier { true } else { false }
            }
        }
        return effective
    }

    static func submit(_ desired: [IndependentTrigger], to state: inout WillpowerState, now: Date) -> [IndependentTrigger] {
        state.pendingChanges.removeAll { if case .trigger = $0.target { state.commitmentDelay == 0 } else { false } }
        guard state.commitmentDelay > 0 else { return desired }
        var effective: [IndependentTrigger] = []
        for trigger in desired {
            guard let current = state.independentTriggers.first(where: { $0.id == trigger.id }) else {
                effective.append(trigger)
                continue
            }
            let enforced = tightened(current, trigger)
            effective.append(enforced)
            record(.trigger(triggerId: trigger.id, desired: trigger), waits: !sameRules(enforced, trigger), state: &state, now: now) { earlier in
                guard case .trigger(_, let earlier?) = earlier else { return true }
                return sameRules(tightened(earlier, trigger), trigger)
            }
        }
        let kept = Set(desired.map(\.id))
        for trigger in state.independentTriggers where !kept.contains(trigger.id) && trigger.isEnabled {
            effective.append(trigger)
            record(.trigger(triggerId: trigger.id, desired: nil), waits: true, state: &state, now: now) { earlier in
                if case .trigger(_, nil) = earlier { true } else { false }
            }
        }
        return effective
    }

    static func setDailyReset(hour: Int, minute: Int, state: inout WillpowerState, now: Date) {
        let time = WillpowerState.clampedResetTime(hour: hour, minute: minute)
        let isSame = time == (state.dailyResetHour, state.dailyResetMinute)
        let waits = state.commitmentDelay > 0 && !isSame
        if !waits { (state.dailyResetHour, state.dailyResetMinute) = time }
        record(.dailyReset(hour: time.hour, minute: time.minute), waits: waits, state: &state, now: now) {
            $0 == .dailyReset(hour: time.hour, minute: time.minute)
        }
    }

    static func setDelay(_ seconds: Int, state: inout WillpowerState, now: Date) {
        let seconds = min(max(seconds, 0), customRange.upperBound)
        let waits = seconds < state.commitmentDelay
        if !waits { state.commitmentDelay = seconds }
        record(.commitmentDelay(seconds: seconds), waits: waits, state: &state, now: now) { earlier in
            if case .commitmentDelay(let earlier) = earlier { seconds >= earlier } else { false }
        }
    }

    static func setEmergencyUnlock(_ isEnabled: Bool, state: inout WillpowerState, now: Date) {
        let waits = isEnabled && !state.emergencyUnlockEnabled && (state.commitmentDelay > 0 || state.hasHeldBlock(at: now))
        if !waits { state.emergencyUnlockEnabled = isEnabled }
        if !isEnabled { state.emergencyRequest = nil }
        record(.emergencyUnlock, waits: waits, state: &state, now: now) { _ in true }
    }

    /// A request that is already open keeps the wait it started with.
    static func setEmergencyUnlockWait(_ seconds: Int, state: inout WillpowerState, now: Date) {
        let seconds = EmergencyUnlock.clampedWait(seconds)
        let waits = seconds < state.emergencyUnlockWait && (state.commitmentDelay > 0 || state.hasHeldBlock(at: now))
        if !waits { state.emergencyUnlockWait = seconds }
        record(.emergencyUnlockWait(seconds: seconds), waits: waits, state: &state, now: now) { earlier in
            if case .emergencyUnlockWait(let earlier) = earlier { seconds >= earlier } else { false }
        }
    }

    /// Turning the exit on or shortening its wait during a locked block would defeat the earlier choice, so both wait for that
    /// block too, also when the block gets longer. Later blocks do not count, or back-to-back schedules would hold the change forever.
    static func keepExitClosed(in state: inout WillpowerState, now: Date) {
        for index in state.pendingChanges.indices {
            switch state.pendingChanges[index].target {
            case .emergencyUnlock, .emergencyUnlockWait: break
            default: continue
            }
            let requestedAt = state.pendingChanges[index].requestedAt
            let blockEnds = state.activeBlocks.filter { $0.isHeld(at: now) && $0.startedAt <= requestedAt }.compactMap(\.expiresAt)
            state.pendingChanges[index].appliesAt = blockEnds.reduce(state.pendingChanges[index].appliesAt, max)
        }
    }

    static func setAppDeletionPrevented(_ isPrevented: Bool, state: inout WillpowerState, now: Date) {
        let waits = !isPrevented && state.preventsAppDeletion && state.commitmentDelay > 0
        if !waits { state.preventsAppDeletion = isPrevented }
        record(.appDeletion, waits: waits, state: &state, now: now) { _ in true }
    }

    /// Adds, keeps, or clears the pending change for one target. A new request that is at least as strict
    /// as the waiting one keeps its time; any other restarts the wait.
    private static func record(_ target: PendingChange.Target, waits: Bool, state: inout WillpowerState, now: Date,
                               keepsTime: (PendingChange.Target) -> Bool) {
        let change = PendingChange(target: target, requestedAt: now, appliesAt: now.addingTimeInterval(TimeInterval(state.commitmentDelay)))
        guard let index = state.pendingChanges.firstIndex(where: { $0.id == change.id }) else {
            if waits { state.pendingChanges.append(change) }
            return
        }
        if !waits {
            state.pendingChanges.remove(at: index)
        } else if keepsTime(state.pendingChanges[index].target) {
            state.pendingChanges[index].target = target
        } else {
            state.pendingChanges[index] = change
        }
    }

    private static func sameRules(_ left: IndependentTrigger, _ right: IndependentTrigger) -> Bool {
        var copy = right
        copy.createdAt = left.createdAt
        copy.updatedAt = left.updatedAt
        guard Set(copy.urlPatterns) == Set(left.urlPatterns) else { return false }
        copy.urlPatterns = left.urlPatterns
        return copy == left
    }

    // MARK: Applying changes that finished waiting

    static func applyDueChanges(to state: inout WillpowerState, now: Date) -> Bool {
        let due = state.pendingChanges.filter { $0.appliesAt <= now }
        guard !due.isEmpty else { return false }
        state.pendingChanges.removeAll { $0.appliesAt <= now }
        for change in due {
            switch change.target {
            case .list(let id, let desired):
                var lists = state.blocklists
                if let desired, let index = lists.firstIndex(where: { $0.id == id }) {
                    lists[index] = desired
                } else {
                    lists.removeAll { $0.id == id }
                }
                DaemonCore.replaceBlocklists(lists, in: &state, now: now)
            case .trigger(let id, let desired):
                if let desired, let index = state.independentTriggers.firstIndex(where: { $0.id == id }) {
                    state.independentTriggers[index] = desired
                } else {
                    state.independentTriggers.removeAll { $0.id == id }
                }
            case .dailyReset(let hour, let minute):
                (state.dailyResetHour, state.dailyResetMinute) = (hour, minute)
            case .commitmentDelay(let seconds):
                state.commitmentDelay = seconds
            case .emergencyUnlock:
                state.emergencyUnlockEnabled = true
            case .emergencyUnlockWait(let seconds):
                state.emergencyUnlockWait = seconds
            case .appDeletion:
                state.preventsAppDeletion = false
            }
        }
        state.lastUpdated = now
        return true
    }
}
