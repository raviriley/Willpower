import SwiftUI

func formatDuration(_ seconds: Int) -> String {
    let hours = seconds / 3600
    let minutes = (seconds % 3600) / 60

    if hours > 0 && minutes > 0 {
        return "\(hours)h \(minutes)m"
    } else if hours > 0 {
        return "\(hours) hour\(hours == 1 ? "" : "s")"
    } else {
        return "\(minutes) minute\(minutes == 1 ? "" : "s")"
    }
}

/// A waiting period in the longest unit that fits it, such as "36 hours" or "14 days".
func waitDescription(_ seconds: Int) -> String {
    if seconds == 604_800 { return "1 week" }
    if seconds >= 86_400, seconds.isMultiple(of: 86_400) { return counted(seconds / 86_400, "day") }
    if seconds >= 3_600, seconds.isMultiple(of: 3_600) { return counted(seconds / 3_600, "hour") }
    return counted(seconds / 60, "minute")
}

/// "5:30 PM" today, "Dec 27, 5:30 PM" on another day.
func formattedEnd(_ date: Date) -> String {
    date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
}

func counted(_ count: Int, _ noun: String) -> String {
    "\(count) \(noun)\(count == 1 ? "" : "s")"
}

/// "9 websites, 2 apps, and adult websites", leaving out what is not there.
func describeContent(domains: Int, apps: Int, keywords: Int, blocksAdultContent: Bool) -> String {
    var parts: [String] = []
    if domains > 0 { parts.append(counted(domains, "website")) }
    if apps > 0 { parts.append(counted(apps, "app")) }
    if keywords > 0 { parts.append(counted(keywords, "keyword")) }
    if blocksAdultContent { parts.append("adult websites") }
    return parts.isEmpty ? "nothing" : parts.formatted(.list(type: .and))
}

func visitCountColor(current: Int, max: Int) -> Color {
    let ratio = Double(current) / Double(max)
    if ratio >= 1.0 {
        return .red
    } else if ratio >= 0.7 {
        return .orange
    } else if ratio >= 0.4 {
        return .yellow
    } else {
        return .green
    }
}
