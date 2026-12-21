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

extension Locale {
    /// False when 24-hour time is on in System Settings > General > Date & Time.
    var uses12HourClock: Bool {
        hourCycle == .oneToTwelve || hourCycle == .zeroToEleven
    }
}

extension ScheduleBasedTrigger.ScheduleWindow {
    var timeRangeDescription: String {
        "\(Self.timeOfDay(startHour, startMinute)) - \(Self.timeOfDay(endHour, endMinute))"
    }

    /// "9 AM" and "9:30 AM", or "09:00" and "09:30" with 24-hour time.
    private static func timeOfDay(_ hour: Int, _ minute: Int) -> String {
        // A fixed day, so a daylight saving change today cannot shift the hour.
        let components = DateComponents(year: 2001, month: 1, day: 1, hour: hour, minute: minute)
        let date = Calendar.current.date(from: components) ?? .now
        let hourOnly = minute == 0 && Locale.current.uses12HourClock
        return date.formatted(hourOnly ? .dateTime.hour() : .dateTime.hour().minute())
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
