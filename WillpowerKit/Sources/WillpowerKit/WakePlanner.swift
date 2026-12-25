import Foundation

/// One stretch of time iOS watches. It wakes the monitor extension when the stretch starts and when it ends.
public struct PlannedWake: Sendable, Hashable {
    public var name: String
    public var start: DateComponents
    public var end: DateComponents
    public var repeats: Bool
}

/// Decides when an iPhone has to wake up, because no daemon runs there.
///
/// iOS allows 20 stretches of at least 15 minutes each. Schedules get one that repeats every day. Ends of
/// blocks and waiting changes get a single stretch that ends at the right minute.
public enum WakePlanner {
    public static let limit = 20
    /// Kept free for ends, or a block could never finish on time.
    public static let reservedForEnds = 4
    static let minimumLength = 15

    public struct Plan: Sendable, Equatable {
        public var wakes: [PlannedWake]
        /// Different schedule times beyond what iOS allows. These start only when the app opens.
        public var skippedSchedules: Int
    }

    /// `state` uses trusted time and iOS uses the system clock, which `state.clockOffset` connects.
    public static func plan(for state: WillpowerState, otherTimes: [Date] = [], now: Date, calendar: Calendar) -> Plan {
        var seen = Set<String>()
        var schedules: [PlannedWake] = []
        for list in state.blocklists where state.hasContent(list) {
            for trigger in list.triggers where trigger.isEnabled && trigger.type == .scheduleBased {
                for window in trigger.scheduleBased?.windows ?? [] where !window.weekdays.isEmpty {
                    let start = window.startHour * 60 + window.startMinute
                    var end = window.endHour * 60 + window.endMinute
                    let length = (end - start + 1_440) % 1_440
                    guard length > 0 else { continue }
                    // A running block plans its own end, so a short window only needs its start.
                    if length < minimumLength { end = (start + minimumLength) % 1_440 }
                    let name = "schedule-\(start)-\(end)"
                    guard seen.insert(name).inserted else { continue }
                    schedules.append(PlannedWake(name: name, start: DateComponents(hour: start / 60, minute: start % 60),
                                                 end: DateComponents(hour: end / 60, minute: end % 60), repeats: true))
                }
            }
        }
        let planned = schedules.prefix(limit - reservedForEnds)

        let times = state.activeBlocks.filter { $0.isRunning(at: now) }.compactMap(\.expiresAt)
            + state.pendingChanges.map(\.appliesAt) + otherTimes
        // Round up, so the block has ended by the time the phone wakes.
        let minutes = Set(times.filter { $0 > now }.map { Int(($0.addingTimeInterval(-state.clockOffset).timeIntervalSince1970 / 60).rounded(.up)) })
        let ends = minutes.sorted().prefix(limit - planned.count).map { minute -> PlannedWake in
            let end = Date(timeIntervalSince1970: TimeInterval(minute * 60))
            let units: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]
            return PlannedWake(
                name: "end-\(minute)",
                start: calendar.dateComponents(units, from: end.addingTimeInterval(TimeInterval(-(minimumLength + 1) * 60))),
                end: calendar.dateComponents(units, from: end),
                repeats: false
            )
        }
        return Plan(wakes: Array(planned) + ends, skippedSchedules: schedules.count - planned.count)
    }
}
