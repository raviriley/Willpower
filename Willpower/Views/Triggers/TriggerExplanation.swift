import SwiftUI
import WillpowerKit

/// Says in plain words what a trigger does.
struct TriggerExplanation: View {
    let trigger: IndependentTrigger
    let viewModel: WillpowerViewModel

    private var domainsToBlock: [String] {
        var seen = Set<String>()
        return trigger.urlPatterns.compactMap { pattern -> String? in
            guard case .blockDomain = pattern.blockAction else { return nil }
            return seen.insert(pattern.associatedDomain).inserted ? pattern.associatedDomain : nil
        }
    }

    private var blocklistsToActivate: [(id: UUID, name: String)] {
        var seen = Set<UUID>()
        return trigger.urlPatterns.compactMap { pattern -> (id: UUID, name: String)? in
            guard case .activateBlocklist(let blocklistId) = pattern.blockAction,
                  seen.insert(blocklistId).inserted,
                  let blocklist = viewModel.blocklists.first(where: { $0.id == blocklistId })
            else { return nil }
            return (id: blocklist.id, name: blocklist.name)
        }
    }

    private var globalResetTimeFormatted: String {
        let date = Calendar.current.date(
            bySettingHour: viewModel.dailyResetHour,
            minute: viewModel.dailyResetMinute,
            second: 0,
            of: Date()
        ) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    private var formattedDuration: String {
        formatDuration(trigger.blockDurationSeconds)
    }

    private var substringPatterns: [String] {
        trigger.urlPatterns.filter { !$0.isRegex }.map(\.pattern)
    }

    private var regexPatterns: [String] {
        trigger.urlPatterns.filter { $0.isRegex }.map(\.pattern)
    }

    var body: some View {
        Section("How It Works") {
            VStack(alignment: .leading, spacing: 12) {
                if !trigger.urlPatterns.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        let timesText = "\(trigger.maxVisits) time\(trigger.maxVisits == 1 ? "" : "s")"
                        Text("When you visit a URL \(timesText) that \(substringPatterns.isEmpty ? "matches regex:" : "contains:")")

                        if !substringPatterns.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(substringPatterns, id: \.self) { pattern in
                                    Text(pattern)
                                        .font(.system(.callout, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        if !regexPatterns.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                if !substringPatterns.isEmpty {
                                    Text("or matches regex:")
                                }
                                ForEach(regexPatterns, id: \.self) { pattern in
                                    Text(pattern)
                                        .font(.system(.callout, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    if !domainsToBlock.isEmpty || !blocklistsToActivate.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            if !domainsToBlock.isEmpty {
                                Text("then \(pluralize("website", "websites", count: domainsToBlock.count)) blocked for \(formattedDuration):")
                                ForEach(domainsToBlock, id: \.self) { domain in
                                    DomainRow(domain: domain)
                                }
                            }

                            if !blocklistsToActivate.isEmpty {
                                let prefix = domainsToBlock.isEmpty ? "then" : "and"
                                Text("\(prefix) \(pluralize("blocklist", "blocklists", count: blocklistsToActivate.count)) activated for \(formattedDuration):")
                                    .padding(.top, domainsToBlock.isEmpty ? 0 : 4)
                                ForEach(blocklistsToActivate, id: \.id) { item in
                                    blocklistRow(item.name)
                                }
                            }
                        }
                    } else {
                        Text("No block actions configured yet.")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                    }

                    Text("Visit count resets daily at \(globalResetTimeFormatted).")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Add URL patterns above to start monitoring.")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    @ViewBuilder
    private func blocklistRow(_ name: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "list.bullet")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Text(name)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func pluralize(_ singular: String, _ plural: String, count: Int) -> String {
        count == 1 ? "this \(singular) is" : "these \(plural) are"
    }
}

struct URLPatternRow: View {
    let pattern: URLPattern
    let viewModel: WillpowerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(pattern.pattern)
                    .font(.system(.body, design: .monospaced))
                if pattern.isRegex {
                    Text("regex")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.2))
                        .clipShape(Capsule())
                }
            }
            Text(actionDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var actionDescription: String {
        switch pattern.blockAction {
        case .blockDomain:
            return "→ blocks \(pattern.associatedDomain)"
        case .activateBlocklist(let blocklistId):
            if let blocklist = viewModel.blocklists.first(where: { $0.id == blocklistId }) {
                return "→ activates \(blocklist.name)"
            }
            return "→ activates blocklist"
        }
    }
}
