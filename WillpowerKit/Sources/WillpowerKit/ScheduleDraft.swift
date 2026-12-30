import Foundation

/// A schedule being edited. Nothing in it counts until the user saves it.
public struct ScheduleDraft: Identifiable, Sendable {
    public let id: UUID
    public let isNew: Bool
    public var isEnabled = true
    public var window = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 17, endMinute: 0,
                                                            weekdays: ScheduleBasedTrigger.ScheduleWindow.weekdaysOnly)

    public init() {
        id = UUID()
        isNew = true
    }

    public init(_ trigger: TriggerConfig) {
        id = trigger.id
        isNew = false
        isEnabled = trigger.isEnabled
        if let first = trigger.scheduleBased?.windows.first { window = first }
    }

    public var isValid: Bool {
        !window.weekdays.isEmpty && (window.startHour, window.startMinute) != (window.endHour, window.endMinute)
    }

    public var endsNextDay: Bool {
        (window.startHour, window.startMinute) > (window.endHour, window.endMinute)
    }
}

extension TriggerConfig {
    /// Whether a schedule is turned on and its hours include `now`.
    public func isOn(at now: Date, calendar: Calendar = .current) -> Bool {
        TriggerEvaluator().evaluateTrigger(self, visitRecords: [], now: now, calendar: calendar).isActive
    }
}

extension BlocklistConfig {
    /// Undoing a waiting change can leave a schedule with more than one window. The editor changes the first.
    public mutating func save(_ schedule: ScheduleDraft) {
        let index = triggers.firstIndex { $0.id == schedule.id }
        let otherWindows = index.flatMap { triggers[$0].scheduleBased?.windows.dropFirst() } ?? []
        let trigger = TriggerConfig(id: schedule.id, type: .scheduleBased,
                                    scheduleBased: ScheduleBasedTrigger(windows: [schedule.window] + otherWindows), isEnabled: schedule.isEnabled)
        if let index { triggers[index] = trigger } else { triggers.append(trigger) }
    }
}

extension WillpowerState {
    /// When the lock of `list` would end if the user saved `schedule` now. Nil when saving locks nothing at once, or
    /// nothing longer than before. Call it on the rules in force, because an old schedule can still wait to be replaced.
    public func lockEnd(saving schedule: ScheduleDraft, in list: BlocklistConfig, now: Date, calendar: Calendar = .current) -> Date? {
        var edited = list
        edited.save(schedule)
        guard schedule.isValid, hasContent(list), !releases.contains(where: { $0.listId == list.id }),
              edited.triggers.contains(where: { $0.id == schedule.id && $0.isOn(at: now, calendar: calendar) }) else { return nil }

        var start = now
        if let block = activeBlocks.first(where: { $0.blocklistId == list.id && $0.isHeld(at: now) }) {
            guard let blockEnd = block.expiresAt else { return nil }
            start = blockEnd
        }
        let enforced = blocklists.first { $0.id == list.id }
        if commitmentDelay > 0, let enforced { edited = Commitment.tightened(enforced, edited) }
        let end = edited.scheduledLockEnd(from: start, calendar: calendar)
        return end > (enforced?.scheduledLockEnd(from: start, calendar: calendar) ?? start) ? end : nil
    }
}

extension BlocklistConfig {
    /// A new lock starts as soon as one ends while any schedule is still on. Schedules that never pause are followed for a week.
    fileprivate func scheduledLockEnd(from start: Date, calendar: Calendar) -> Date {
        var end = start
        while end < start + 604_800 {
            let ends = triggers.filter { $0.type == .scheduleBased }.compactMap { trigger -> Date? in
                guard case .active(let end) = TriggerEvaluator().evaluateTrigger(trigger, visitRecords: [], now: end, calendar: calendar) else { return nil }
                return end
            }
            guard let next = ends.max(), next > end else { break }
            end = next
        }
        return end
    }
}
