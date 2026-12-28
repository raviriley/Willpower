import Foundation

/// A website and the app that shows the same content, which an iPhone blocks separately.
public struct SiteApp: Sendable, Hashable, Identifiable {
    /// The user's choice of app is saved under this name.
    public let site: String
    /// Missing when Willpower knows no app for the website. It may still have one.
    public let appName: String?
    /// A URL scheme that only the app opens. Missing when it is not known.
    public let scheme: String?
    public var id: String { site }
    public var name: String { appName ?? site }
}

extension SiteCatalog {
    /// Name and URL scheme by website. The iPhone app asks iOS whether an app opens the scheme, which tells whether it is installed.
    /// The app's `Info.plist` has to list every scheme, and builds with the iOS 27 SDK may list 25.
    private static let knownApps: [String: (name: String, scheme: String?)] = [
        "x.com": ("X", "twitter"), "youtube.com": ("YouTube", "youtube"), "music.youtube.com": ("YouTube Music", "youtubemusic"),
        "instagram.com": ("Instagram", "instagram"), "facebook.com": ("Facebook", "fb"), "messenger.com": ("Messenger", "fb-messenger"),
        "tiktok.com": ("TikTok", "snssdk1233"), "reddit.com": ("Reddit", "reddit"), "snapchat.com": ("Snapchat", "snapchat"),
        "linkedin.com": ("LinkedIn", "linkedin"), "threads.com": ("Threads", "barcelona"), "bsky.app": ("Bluesky", "bluesky"),
        "pinterest.com": ("Pinterest", "pinterest"), "tumblr.com": ("Tumblr", "tumblr"), "discord.com": ("Discord", "discord"),
        "whatsapp.com": ("WhatsApp", "whatsapp"), "netflix.com": ("Netflix", "nflx"), "hulu.com": ("Hulu", "hulu"),
        "disneyplus.com": ("Disney+", "disneyplus"), "primevideo.com": ("Prime Video", "aiv"), "hbomax.com": ("HBO Max", "hbomax"),
        "twitch.tv": ("Twitch", "twitch"), "spotify.com": ("Spotify", "spotify"), "roblox.com": ("Roblox", "roblox"),
        "peacocktv.com": ("Peacock", nil), "rumble.com": ("Rumble", nil), "kick.com": ("Kick", nil), "quora.com": ("Quora", nil),
        "9gag.com": ("9GAG", nil), "vk.com": ("VK", nil), "cnn.com": ("CNN", nil), "nytimes.com": ("New York Times", nil),
        "bbc.com": ("BBC", nil), "foxnews.com": ("Fox News", nil), "theguardian.com": ("Guardian", nil),
        "washingtonpost.com": ("Washington Post", nil), "tinder.com": ("Tinder", nil), "hinge.co": ("Hinge", nil),
        "bumble.com": ("Bumble", nil), "amazon.com": ("Amazon", nil), "ebay.com": ("eBay", nil), "temu.com": ("Temu", nil), "shein.com": ("SHEIN", nil)
    ]

    /// The apps an iPhone can look for.
    public static var detectableApps: [SiteApp] { knownApps.keys.map(app(for:)).filter { $0.scheme != nil } }

    /// Sister sites such as twitter.com and x.com share one app. A subdomain has its own entry, because blocking
    /// old.reddit.com should not block the Reddit app.
    public static func app(for domain: String) -> SiteApp {
        let sisters = sites(blocking: DomainParser.hostName(domain) ?? domain)
        let site = sisters.first { knownApps[$0] != nil } ?? sisters[0]
        return SiteApp(site: site, appName: knownApps[site]?.name, scheme: knownApps[site]?.scheme)
    }
}

extension DaemonCore {
    /// The websites that blocklists, visit triggers, and running blocks can block, known apps first.
    /// `withoutOwnApps` leaves out lists the user already picked apps for, because nobody can tell which apps those are.
    public static func siteApps(in state: WillpowerState, withoutOwnApps: Bool = false) -> [SiteApp] {
        let skipped = withoutOwnApps ? state.listsWithDeviceApps : []
        let lists = desiredLists(in: state).filter { $0.mode == .block && !skipped.contains($0.id) }.flatMap(\.domains)
        let triggers = desiredTriggers(in: state).filter(\.isEnabled).flatMap(\.urlPatterns)
            .filter { $0.blockAction == .blockDomain }.map(\.associatedDomain)
        let blocks = state.activeBlocks.filter { $0.mode == .block && !skipped.contains($0.blocklistId) }.flatMap(\.domains)
        return sorted(Set((lists + triggers + blocks).map(SiteCatalog.app(for:))))
    }

    public static func sorted(_ apps: Set<SiteApp>) -> [SiteApp] {
        apps.sorted {
            if ($0.appName == nil) != ($1.appName == nil) { return $0.appName != nil }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

extension WillpowerState {
    /// The list or trigger a block came from. Nil when it started on another device and neither has arrived yet.
    public func name(of block: ActiveBlock) -> String? {
        blocklists.first { $0.id == block.blocklistId }?.name ?? independentTriggers.first { $0.id == block.triggerId }?.name
    }
}
