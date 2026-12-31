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

/// Shown before an allowlist starts beside blocks that keep some of its sites closed.
func closedSitesNote(_ count: Int) -> String {
    "\(counted(count, "website")) on this list will stay blocked. Either a running blocklist covers \(count == 1 ? "it" : "them"), or you added \(count == 1 ? "it" : "them") after a locked allowlist started."
}

extension BlocklistConfig {
    var contentSummary: String {
        mode == .allow
            ? counted(domains.count, "website")
            : describeContent(domains: domains.count, apps: apps.count, keywords: keywords.count, blocksAdultContent: blocksAdultContent)
    }
}

extension PendingChange {
    func title(in state: WillpowerState) -> String {
        switch target {
        case .list(let id, let desired):
            let name = desired?.name ?? state.blocklists.first { $0.id == id }?.name ?? "a list"
            return desired == nil ? "Delete \(name)" : "Change \(name)"
        case .trigger(let id, let desired):
            let name = desired?.name ?? state.independentTriggers.first { $0.id == id }?.name ?? "a trigger"
            return desired == nil ? "Delete \(name)" : "Change \(name)"
        case .dailyReset(let hour, let minute):
            let time = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
            return "Reset visits at \(time.formatted(date: .omitted, time: .shortened))"
        case .commitmentDelay(let seconds):
            return seconds == 0 ? "Turn off Commitment" : "Shorten Commitment to \(waitDescription(seconds))"
        case .emergencyUnlock:
            return "Turn on Emergency Unlock"
        case .emergencyUnlockWait(let seconds):
            return seconds == 0 ? "Remove Unlock Wait" : "Shorten Unlock Wait to \(waitDescription(seconds))"
        case .appDeletion:
            return "Turn off Prevent App Uninstall"
        }
    }
}

/// Ends every question about deleting something.
func deletionNote(commitmentDelay: Int) -> String {
    commitmentDelay == 0
        ? "This cannot be undone."
        : "Commitment is on, so this takes effect in \(waitDescription(commitmentDelay)). Until then, you can undo it."
}

/// Shown before the user saves a list while Commitment is on.
func commitmentNote(for mode: BlocklistMode, delay: Int) -> String {
    "Commitment is on. \(mode == .block ? "Removing something from" : "Adding a website to") this list later takes \(waitDescription(delay))."
}

/// Allowlists only. A site added to a blocklist always counts at once.
struct StrictModeSection: View {
    @Binding var isStrict: Bool
    let block: ActiveBlock?
    let commitmentDelay: Int

    var body: some View {
        Section {
            Toggle("Strict Mode", isOn: $isStrict)
        } footer: {
            Text(note)
        }
    }

    private var note: String {
        if isStrict { return "Websites you add during a block stay blocked until it ends." }
        if block?.allowsAdditions == false { return "The running block stays strict until it ends. This change applies to the next one." }
        let additions = commitmentDelay > 0 ? "Websites you add during a block open after your Commitment wait." : "Websites you add during a block open right away."
        return "\(additions) Turn on Strict Mode once the list has every website you need."
    }
}

/// The setup text for Commitment, with the wait to pick inside the sentence.
struct CommitmentSentence: View {
    @Binding var delay: Int

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { start }
                VStack(spacing: 0) { start }
            }
            Text("to remove an app from a block you've committed to.")
        }
    }

    @ViewBuilder private var start: some View {
        Text("With Commitment on, it takes")
        WaitPicker(title: "Commitment", options: .commitment, includesZero: false, seconds: $delay) { Text("Wait") }
            .labelsHidden()
            .fixedSize()
    }
}

struct SyncedDeviceRow: View {
    let device: SyncedDevice

    /// Devices report only the hour, rounded down, so that they don't sync all the time.
    private var lastSeen: String {
        device.lastSeen > .now - 7_200 ? "recently" : device.lastSeen.formatted(.relative(presentation: .named))
    }

    var body: some View {
        HStack {
            Label(device.name, systemImage: device.kind.icon)
            Spacer()
            if device.isProtected {
                Text("Seen \(lastSeen)")
                    .foregroundStyle(.secondary)
            } else {
                Text("Blocking is off")
                    .foregroundStyle(.orange)
            }
        }
    }
}

extension SyncedDevice.Kind {
    var icon: String {
        switch self {
        case .mac: "desktopcomputer"
        case .phone: "iphone"
        case .pad: "ipad"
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
        "\(Self.timeOfDay(startHour, startMinute)) to \(Self.timeOfDay(endHour, endMinute))"
    }

    /// "on weekdays from 9 AM to 5 PM", to use inside a sentence.
    var sentence: String {
        let days = switch weekdays {
        case Self.everyday: "every day"
        case Self.weekdaysOnly: "on weekdays"
        case Self.weekendsOnly: "on weekends"
        default: "on " + weekdays.sorted().compactMap { day in WeekdayName.all.first { $0.id == day }?.short }.formatted(.list(type: .and))
        }
        return "\(days) from \(timeRangeDescription)"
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
