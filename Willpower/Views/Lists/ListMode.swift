import SwiftUI
import WillpowerKit

struct ListPreset: Identifiable {
    let name: String
    let icon: String
    let domains: [String]
    let subtitle: String?
    /// A Mac finds these by itself. The iPhone app asks the user to choose them in Apple's app picker, because an app can't choose for them.
    var apps: Apps = .named([])
    var id: String { name }

    enum Apps {
        case named([String])
        /// On an iPhone, Apple's Games category has only games in it. Its other categories also cover apps people want to keep, such as Spotify in Entertainment.
        case everyGame
    }
}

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
    let newIcon: String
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
    let domainTitle: String
    let domainHelp: String
    let domainFooter: String
    let activeDomainFooter: String?
    let domainExample: String
    let lockLabel: String
    let startLabel: String
    let presets: [ListPreset]

    static func forMode(_ mode: BlocklistMode) -> Self {
        switch mode {
        case .block:
            return Self(
                mode: mode, tint: .accentColor, activeTint: .orange, lockedTint: .red,
                activationIcon: "play.fill", namePlaceholder: "Blocklist Name", defaultName: "New Blocklist",
                navigationTitle: "Blocklist", listsTitle: "Blocklists", newLabel: "New Blocklist", newIcon: "shield",
                emptyTitle: "No Blocklists", emptyDescription: "A blocklist groups the websites and apps you want to block together. Start it yourself, or let a schedule or trigger start it.", emptyAction: "Create Blocklist",
                selectTitle: "Select a Blocklist", selectDescription: "Choose a blocklist from the list to view details",
                missingTitle: "Blocklist Not Found", missingDescription: "This blocklist may have been deleted",
                caution: nil, inactiveDescription: "This blocklist is not blocking anything right now",
                triggerDescription: "A trigger starts this blocklist on a schedule or after too many visits.",
                activeTitle: "Blocklist is Active", activeDescription: "You can add to the list but cannot remove anything until the block expires.",
                lockedDescription: "This block cannot be deactivated until it expires", deactivateLabel: "Deactivate Block", deactivateTitle: "Deactivate Block?",
                deactivateMessage: { "This will immediately unblock everything in \"\($0)\". Are you sure?" },
                deleteLabel: "Delete Blocklist",
                domainTitle: "Blocked Websites", domainHelp: "Cannot remove while blocklist is active",
                domainFooter: "Paste a URL or a list of websites. Separate them with commas, spaces, or new lines.",
                activeDomainFooter: "New websites will be blocked immediately.", domainExample: "youtube.com",
                lockLabel: "Lock Block", startLabel: "Start Block",
                presets: [
                    .init(name: "Social Media", icon: "bubble.left.and.bubble.right", domains: ["twitter.com", "x.com", "facebook.com", "instagram.com", "tiktok.com", "snapchat.com", "linkedin.com", "threads.com", "reddit.com"], subtitle: nil,
                          apps: .named(["TikTok", "Instagram", "Facebook", "Snapchat", "X", "LinkedIn", "Threads", "Reddit"])),
                    .init(name: "News & Reddit", icon: "newspaper", domains: ["reddit.com", "news.ycombinator.com", "cnn.com", "nytimes.com", "bbc.com", "foxnews.com", "theguardian.com", "washingtonpost.com"], subtitle: nil,
                          apps: .named(["Reddit", "CNN", "NYTimes", "BBC", "Fox News", "The Guardian", "Washington Post"])),
                    .init(name: "Videos & Streaming", icon: "play.rectangle", domains: ["youtube.com", "netflix.com", "hulu.com", "disneyplus.com", "primevideo.com", "hbomax.com", "peacocktv.com", "twitch.tv", "rumble.com", "kick.com", "parti.com"], subtitle: nil,
                          apps: .named(["YouTube", "Netflix", "Hulu", "Disney+", "Prime Video", "HBO Max", "Peacock", "Twitch", "Rumble", "Kick"])),
                    .init(name: "Gaming", icon: "gamecontroller", domains: ["steampowered.com", "twitch.tv", "epicgames.com", "roblox.com", "ea.com", "battle.net"], subtitle: nil,
                          apps: .everyGame)
                ])
        case .allow:
            return Self(
                mode: mode, tint: .green, activeTint: .mint, lockedTint: .green,
                activationIcon: "checkmark.shield.fill", namePlaceholder: "Allowlist Name", defaultName: "New Allowlist",
                navigationTitle: "Allowlist", listsTitle: "Allowlists", newLabel: "New Allowlist", newIcon: "checkmark.shield",
                emptyTitle: "No Allowlists", emptyDescription: "An allowlist blocks every website except the ones on it.", emptyAction: "Create Allowlist",
                selectTitle: "Select an Allowlist", selectDescription: "Choose an allowlist from the list to view details",
                missingTitle: "Allowlist Not Found", missingDescription: "This allowlist may have been deleted",
                caution: "A running allowlist blocks **all** websites except the ones listed below. Add every website you need before you start it.",
                inactiveDescription: "Only the listed websites will be accessible when active",
                triggerDescription: "A trigger starts this allowlist on a schedule or after too many visits.",
                activeTitle: "Allowlist is Active", activeDescription: "You can remove allowed websites now. Websites you add are allowed right away.",
                lockedDescription: "This allowlist cannot be deactivated until it expires", deactivateLabel: "Deactivate Allowlist", deactivateTitle: "Deactivate Allowlist?",
                deactivateMessage: { _ in "This will restore normal browsing. All websites will become accessible again." },
                deleteLabel: "Delete Allowlist",
                domainTitle: "Allowed Websites", domainHelp: "Cannot remove while allowlist is active",
                domainFooter: "Only these websites will be accessible. All other websites will be blocked.",
                activeDomainFooter: nil, domainExample: "google.com",
                lockLabel: "Lock Allowlist", startLabel: "Start Allowlist",
                presets: [
                    .init(name: "Work Focus", icon: "briefcase", domains: ["google.com", "gmail.com", "github.com", "stackoverflow.com", "slack.com", "notion.com", "linear.app", "figma.com"], subtitle: "for work"),
                    .init(name: "Study Mode", icon: "book", domains: ["google.com", "wikipedia.org", "khanacademy.org", "coursera.org", "wolframalpha.com"], subtitle: "for studying")
                ])
        }
    }
}
