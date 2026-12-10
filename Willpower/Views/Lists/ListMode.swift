import SwiftUI
import WillpowerKit

struct ListPreset: Identifiable {
    let name: String
    let icon: String
    let domains: [String]
    let subtitle: String?
    var id: String { name }
}

/// All visible copy, colors, and historically different editing rules for each list mode.
struct ListMode {
    let mode: BlocklistMode
    let tint: Color
    let activeTint: Color
    let lockedTint: Color
    let activationIcon: String
    let namePlaceholder: String
    let defaultName: String
    let navigationTitle: String
    let listsTitle: String
    let newLabel: String
    let emptyTitle: String
    let emptyDescription: String
    let emptyAction: String
    let selectTitle: String
    let selectDescription: String
    let missingTitle: String
    let missingDescription: String
    let caution: String?
    let inactiveDescription: String
    let triggerDescription: String
    let activeTitle: String
    let activeDescription: String
    let lockedDescription: String
    let deactivateLabel: String
    let deactivateTitle: String
    let deactivateMessage: (String) -> String
    let deleteLabel: String
    let deleteTitle: String
    let deleteMessage: (BlocklistConfig) -> String
    let domainTitle: String
    let domainHelp: String
    let domainFooter: String
    let activeDomainFooter: String?
    let domainExample: String
    let activationVerb: String
    let lockLabel: String
    let lockWarning: String
    let startLabel: String
    let allowEmptyActivation: Bool
    let allowEmptySave: Bool
    let domainLockSource: DomainLockSource
    let presets: [ListPreset]

    enum DomainLockSource { case originalDomains, activeSnapshot }

    static func forMode(_ mode: BlocklistMode) -> Self {
        switch mode {
        case .block:
            return Self(
                mode: mode, tint: .accentColor, activeTint: .orange, lockedTint: .red,
                activationIcon: "play.fill", namePlaceholder: "Blocklist Name", defaultName: "New Blocklist",
                navigationTitle: "Blocklist", listsTitle: "Blocklists", newLabel: "New Blocklist",
                emptyTitle: "No Blocklists", emptyDescription: "Create a blocklist to group distracting websites together. Block them manually or automatically with schedules and triggers.", emptyAction: "Create Blocklist",
                selectTitle: "Select a Blocklist", selectDescription: "Choose a blocklist from the list to view details",
                missingTitle: "Blocklist Not Found", missingDescription: "This blocklist may have been deleted",
                caution: nil, inactiveDescription: "This blocklist is not currently blocking any domains",
                triggerDescription: "Triggers automatically activate this blocklist based on schedules or visit counts.",
                activeTitle: "Blocklist is Active", activeDescription: "You can add new domains but cannot remove existing ones until the block expires.",
                lockedDescription: "This block cannot be deactivated until it expires", deactivateLabel: "Deactivate Block", deactivateTitle: "Deactivate Block?",
                deactivateMessage: { "This will immediately unblock all domains in \"\($0)\". Are you sure?" },
                deleteLabel: "Delete Blocklist", deleteTitle: "Delete Blocklist?",
                deleteMessage: { list in
                    let count = list.triggers.filter { $0.type == .scheduleBased }.count
                    return count > 0 ? "This will also delete \(count) schedule(s) attached to \"\(list.name)\". This cannot be undone." : "Are you sure you want to delete \"\(list.name)\"? This cannot be undone."
                },
                domainTitle: "Blocked Domains", domainHelp: "Cannot remove while blocklist is active",
                domainFooter: "Paste a URL or a list of domains (separated by commas, spaces or new lines) to add them right away.",
                activeDomainFooter: "New domains will be blocked immediately.", domainExample: "youtube.com",
                activationVerb: "blocked", lockLabel: "Lock Block", lockWarning: "This block cannot be cancelled once started", startLabel: "Start Block",
                allowEmptyActivation: true, allowEmptySave: false, domainLockSource: .originalDomains,
                presets: [
                    .init(name: "Social Media", icon: "bubble.left.and.bubble.right", domains: ["twitter.com", "x.com", "facebook.com", "instagram.com", "tiktok.com", "snapchat.com", "linkedin.com", "threads.com", "reddit.com"], subtitle: nil),
                    .init(name: "News & Reddit", icon: "newspaper", domains: ["reddit.com", "news.ycombinator.com", "cnn.com", "nytimes.com", "bbc.com", "foxnews.com", "theguardian.com", "washingtonpost.com"], subtitle: nil),
                    .init(name: "Videos & Streaming", icon: "play.rectangle", domains: ["youtube.com", "netflix.com", "hulu.com", "disneyplus.com", "primevideo.com", "hbomax.com", "peacocktv.com", "twitch.tv", "rumble.com", "kick.com", "parti.com"], subtitle: nil),
                    .init(name: "Gaming", icon: "gamecontroller", domains: ["steampowered.com", "discord.com", "twitch.tv", "epicgames.com", "roblox.com", "ea.com", "battle.net"], subtitle: nil)
                ])
        case .allow:
            return Self(
                mode: mode, tint: .green, activeTint: .mint, lockedTint: .green,
                activationIcon: "checkmark.shield.fill", namePlaceholder: "Allow List Name", defaultName: "New Allowlist",
                navigationTitle: "Allow List", listsTitle: "Allowlists", newLabel: "New Allowlist",
                emptyTitle: "No Allowlists", emptyDescription: "An allow list restricts browsing to only the domains you specify. Everything else is blocked.", emptyAction: "Create Allowlist",
                selectTitle: "Select an Allow List", selectDescription: "Choose an allow list from the list to view details",
                missingTitle: "Allow List Not Found", missingDescription: "This allow list may have been deleted",
                caution: "An active allow list blocks **all** websites except the ones listed below. Make sure you've added every domain you need before activating.",
                inactiveDescription: "Only the listed domains will be accessible when active",
                triggerDescription: "Triggers automatically activate this allow list based on schedules or visit counts.",
                activeTitle: "Allow List is Active", activeDescription: "You can add new domains but cannot remove existing ones until it expires.",
                lockedDescription: "This allow list cannot be deactivated until it expires", deactivateLabel: "Deactivate Allow List", deactivateTitle: "Deactivate Allow List?",
                deactivateMessage: { _ in "This will restore normal browsing. All websites will become accessible again." },
                deleteLabel: "Delete Allow List", deleteTitle: "Delete Allow List?",
                deleteMessage: { "Are you sure you want to delete \"\($0.name)\"? This cannot be undone." },
                domainTitle: "Allowed Domains", domainHelp: "Cannot remove while allow list is active",
                domainFooter: "Only these domains will be accessible. All other websites will be blocked.",
                activeDomainFooter: nil, domainExample: "google.com",
                activationVerb: "allowed", lockLabel: "Lock Allow List", lockWarning: "This allow list cannot be cancelled once started", startLabel: "Start Allow List",
                allowEmptyActivation: false, allowEmptySave: true, domainLockSource: .activeSnapshot,
                presets: [
                    .init(name: "Work Focus", icon: "briefcase", domains: ["google.com", "gmail.com", "github.com", "stackoverflow.com", "slack.com", "notion.com", "linear.app", "figma.com"], subtitle: "Productivity apps and tools"),
                    .init(name: "Study Mode", icon: "book", domains: ["google.com", "wikipedia.org", "khanacademy.org", "coursera.org", "wolframalpha.com"], subtitle: "Educational resources")
                ])
        }
    }
}
