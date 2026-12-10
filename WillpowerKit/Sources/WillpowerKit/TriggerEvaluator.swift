import Foundation

public struct TriggerEvaluator: Sendable {

    public enum EvaluationResult: Sendable, Equatable {
        case inactive
        /// Block should be active until date (nil = indefinite for schedule-based)
        case active(expiresAt: Date?)
        case pendingVisitCount(current: Int, threshold: Int)
    }

    public init() {}

    public func evaluateTrigger(
        _ trigger: TriggerConfig,
        visitRecords: [VisitRecord],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> EvaluationResult {
        guard trigger.isEnabled else {
            return .inactive
        }

        switch trigger.type {
        case .timeBased:
            return evaluateTimeBased(trigger.timeBased, now: now)

        case .scheduleBased:
            return evaluateScheduleBased(trigger.scheduleBased, now: now, calendar: calendar)

        case .visitCount:
            return evaluateVisitCount(trigger.visitCount, visitRecords: visitRecords, now: now)
        }
    }

    private func evaluateTimeBased(_ config: TimeBasedTrigger?, now: Date) -> EvaluationResult {
        guard let config else { return .inactive }

        if let endTime = config.endTime {
            if now < endTime {
                return .active(expiresAt: endTime)
            } else {
                return .inactive
            }
        }

        return .inactive
    }

    private func evaluateScheduleBased(_ config: ScheduleBasedTrigger?, now: Date, calendar: Calendar) -> EvaluationResult {
        guard let config else { return .inactive }

        let weekday = calendar.component(.weekday, from: now)
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let currentMinutes = hour * 60 + minute

        let yesterday = weekday == 1 ? 7 : weekday - 1

        for window in config.windows {
            let windowStart = window.startHour * 60 + window.startMinute
            let windowEnd = window.endHour * 60 + window.endMinute
            let isOvernightWindow = windowStart > windowEnd

            if isOvernightWindow {
                let inEveningPortion = window.weekdays.contains(weekday) && currentMinutes >= windowStart
                let inMorningPortion = window.weekdays.contains(yesterday) && currentMinutes < windowEnd

                if inEveningPortion || inMorningPortion {
                    var expiresAt = calculateEndTime(
                        hour: window.endHour,
                        minute: window.endMinute,
                        from: now,
                        calendar: calendar
                    )

                    if inEveningPortion {
                        expiresAt = calendar.date(byAdding: .day, value: 1, to: expiresAt) ?? expiresAt
                    }

                    return .active(expiresAt: expiresAt)
                }
            } else {
                guard window.weekdays.contains(weekday) else { continue }

                if currentMinutes >= windowStart && currentMinutes < windowEnd {
                    let expiresAt = calculateEndTime(
                        hour: window.endHour,
                        minute: window.endMinute,
                        from: now,
                        calendar: calendar
                    )
                    return .active(expiresAt: expiresAt)
                }
            }
        }

        return .inactive
    }

    private func calculateEndTime(hour: Int, minute: Int, from date: Date, calendar: Calendar) -> Date {
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = hour
        components.minute = minute
        components.second = 0
        return calendar.date(from: components) ?? date
    }

    private func evaluateVisitCount(
        _ config: VisitCountTrigger?,
        visitRecords: [VisitRecord],
        now: Date
    ) -> EvaluationResult {
        guard let config else { return .inactive }

        var totalVisits = 0

        for pattern in config.urlPatterns {
            if let record = visitRecords.first(where: { $0.patternId == pattern.id }) {
                totalVisits += record.visitCount
            }
        }

        if totalVisits >= config.maxVisits {
            let expiresAt = now.addingTimeInterval(TimeInterval(config.blockDurationSeconds))
            return .active(expiresAt: expiresAt)
        }

        return .pendingVisitCount(current: totalVisits, threshold: config.maxVisits)
    }

}

extension TriggerEvaluator.EvaluationResult {
    public var isActive: Bool {
        if case .active = self {
            return true
        }
        return false
    }
}
