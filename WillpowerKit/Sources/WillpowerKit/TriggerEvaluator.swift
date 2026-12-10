//
//  TriggerEvaluator.swift
//  WillpowerKit
//
//  Created by Ravi Riley on 12/29/25.
//

import Foundation

/// Evaluates trigger conditions for blocklists
public struct TriggerEvaluator: Sendable {

    // MARK: - Types

    /// Result of evaluating a trigger or blocklist
    public enum EvaluationResult: Sendable, Equatable {
        /// Block should not be active
        case inactive
        /// Block should be active until date (nil = indefinite for schedule-based)
        case active(expiresAt: Date?)
        /// Waiting for visit count threshold
        case pendingVisitCount(current: Int, threshold: Int)
    }

    // MARK: - Initialization

    public init() {}

    // MARK: - Public API

    /// Evaluate a single trigger
    /// - Parameters:
    ///   - trigger: The trigger configuration to evaluate
    ///   - visitRecords: Current visit records for visit-count triggers
    /// - Returns: Evaluation result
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

    // MARK: - Time-Based Evaluation

    private func evaluateTimeBased(_ config: TimeBasedTrigger?, now: Date) -> EvaluationResult {
        guard let config else { return .inactive }

        // Check absolute end time
        if let endTime = config.endTime {
            if now < endTime {
                return .active(expiresAt: endTime)
            } else {
                return .inactive
            }
        }

        // Duration-based requires knowing when block was activated
        // This is typically handled by ActiveBlock.expiresAt when the block is created
        // If we only have duration without an active block, we can't evaluate it here
        return .inactive
    }

    // MARK: - Schedule-Based Evaluation

    private func evaluateScheduleBased(_ config: ScheduleBasedTrigger?, now: Date, calendar: Calendar) -> EvaluationResult {
        guard let config else { return .inactive }

        let weekday = calendar.component(.weekday, from: now)
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let currentMinutes = hour * 60 + minute

        // Yesterday's weekday (Sunday=1 wraps to Saturday=7)
        let yesterday = weekday == 1 ? 7 : weekday - 1

        for window in config.windows {
            let windowStart = window.startHour * 60 + window.startMinute
            let windowEnd = window.endHour * 60 + window.endMinute
            let isOvernightWindow = windowStart > windowEnd

            if isOvernightWindow {
                // Overnight window (e.g., 22:00 - 06:00)
                // Check both evening portion (today) and morning portion (yesterday's overnight)
                let inEveningPortion = window.weekdays.contains(weekday) && currentMinutes >= windowStart
                let inMorningPortion = window.weekdays.contains(yesterday) && currentMinutes < windowEnd

                if inEveningPortion || inMorningPortion {
                    var expiresAt = calculateEndTime(
                        hour: window.endHour,
                        minute: window.endMinute,
                        from: now,
                        calendar: calendar
                    )

                    // If we're in the evening portion (after start), end time is tomorrow
                    if inEveningPortion {
                        expiresAt = calendar.date(byAdding: .day, value: 1, to: expiresAt) ?? expiresAt
                    }
                    // If we're in morning portion, end time is today (already correct)

                    return .active(expiresAt: expiresAt)
                }
            } else {
                // Normal window (e.g., 09:00 - 17:00)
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

    // MARK: - Visit Count Evaluation

    private func evaluateVisitCount(
        _ config: VisitCountTrigger?,
        visitRecords: [VisitRecord],
        now: Date
    ) -> EvaluationResult {
        guard let config else { return .inactive }

        // Sum visits across all monitored patterns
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

// MARK: - Evaluation Result Extensions

extension TriggerEvaluator.EvaluationResult {
    /// Whether this result indicates the block should be active
    public var isActive: Bool {
        if case .active = self {
            return true
        }
        return false
    }
}
