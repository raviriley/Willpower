import SwiftUI
import WillpowerKit

struct WeekdayName: Identifiable {
    let id: Int
    let veryShort: String
    let short: String

    static let all: [WeekdayName] = (1...7).map { day in
        WeekdayName(
            id: day,
            veryShort: Calendar.current.veryShortWeekdaySymbols[day - 1],
            short: Calendar.current.shortWeekdaySymbols[day - 1]
        )
    }
}

extension TriggerType {
    var icon: String {
        switch self {
        case .timeBased: return "clock"
        case .scheduleBased: return "calendar.badge.clock"
        case .visitCount: return "eye"
        }
    }

    var displayName: String {
        switch self {
        case .timeBased: return "Time-Based"
        case .scheduleBased: return "Scheduled"
        case .visitCount: return "Visit Count"
        }
    }
}

extension TriggerConfig {
    var summary: String {
        switch type {
        case .timeBased:
            if let tb = timeBased {
                if let duration = tb.durationSeconds {
                    return formatDuration(duration)
                } else if let endTime = tb.endTime {
                    return "Until \(endTime.formatted(date: .omitted, time: .shortened))"
                }
            }
            return "Not configured"

        case .scheduleBased:
            if let sb = scheduleBased, let window = sb.windows.first {
                return "\(window.timeRangeDescription) \(window.weekdaysDescription)"
            }
            return "Not configured"

        case .visitCount:
            if let vc = visitCount {
                let visitWord = vc.maxVisits == 1 ? "visit" : "visits"
                return "After \(vc.maxVisits) \(visitWord), block for \(formatDuration(vc.blockDurationSeconds))"
            }
            return "Not configured"
        }
    }
}

extension ScheduleBasedTrigger.ScheduleWindow {
    var timeRangeDescription: String {
        func format12Hour(_ hour: Int, _ minute: Int) -> String {
            let isAM = hour < 12
            var hour12 = hour % 12
            if hour12 == 0 { hour12 = 12 }
            let period = isAM ? "AM" : "PM"
            if minute == 0 {
                return "\(hour12) \(period)"
            } else {
                return "\(hour12):\(String(format: "%02d", minute)) \(period)"
            }
        }
        let startTime = format12Hour(startHour, startMinute)
        let endTime = format12Hour(endHour, endMinute)
        return "\(startTime) - \(endTime)"
    }

    var weekdaysDescription: String {
        let sortedDays = weekdays.sorted()
        if weekdays == Self.everyday {
            return "Every day"
        } else if weekdays == Self.weekdaysOnly {
            return "Weekdays"
        } else if weekdays == Self.weekendsOnly {
            return "Weekends"
        } else {
            return sortedDays.compactMap { day in WeekdayName.all.first { $0.id == day }?.short }.joined(separator: ", ")
        }
    }
}

extension ActiveBlock.BlockReason {
    var displayName: String {
        switch self {
        case .manualActivation, .timeBasedTrigger:
            return "Manual activation"
        case .scheduleBasedTrigger:
            return "Scheduled"
        case .visitCountTrigger:
            return "Visit threshold exceeded"
        }
    }

    var iconName: String {
        switch self {
        case .manualActivation, .timeBasedTrigger:
            return "play.fill"
        case .scheduleBasedTrigger:
            return "calendar.badge.clock"
        case .visitCountTrigger:
            return "eye.trianglebadge.exclamationmark"
        }
    }

    var color: Color {
        switch self {
        case .manualActivation, .timeBasedTrigger:
            return .blue
        case .scheduleBasedTrigger:
            return .purple
        case .visitCountTrigger:
            return .orange.opacity(0.8)
        }
    }
}
