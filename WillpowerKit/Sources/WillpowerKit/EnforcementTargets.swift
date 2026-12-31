import Foundation

/// Everything the running blocks ask the system to enforce.
public struct EnforcementTargets: Sendable, Equatable {
    public var blockedDomains: Set<String>
    public var allowedDomains: Set<String>
    public var isAllowListActive: Bool
    public var blocksAdultContent: Bool
    public var keywords: Set<String>
    /// Bundle identifiers of Mac apps to quit.
    public var blockedApps: Set<String>

    public init(blockedDomains: Set<String> = [], allowedDomains: Set<String> = [], isAllowListActive: Bool = false,
                blocksAdultContent: Bool = false, keywords: Set<String> = [], blockedApps: Set<String> = []) {
        self.blockedDomains = blockedDomains
        self.allowedDomains = allowedDomains
        self.isAllowListActive = isAllowListActive
        self.blocksAdultContent = blocksAdultContent
        self.keywords = keywords
        self.blockedApps = blockedApps
    }

    /// Host names to stop resolving, including known subdomains and sister sites.
    public var hostNames: Set<String> {
        var names = Set(blockedDomains.flatMap(SiteCatalog.hostNames(blocking:)))
        // The firewall cannot tell YouTube from the Google sites an allowlist permits, so names have to.
        if isAllowListActive, allowedDomains.contains(where: SiteCatalog.isServedByGoogle),
           !allowedDomains.contains(where: SiteCatalog.isYouTube) {
            names.formUnion(SiteCatalog.hostNames(blocking: "youtube.com"))
        }
        if !blockedDomains.isEmpty || isAllowListActive || blocksAdultContent {
            names.formUnion(SiteCatalog.privateRelayHosts)
        }
        return names
    }

    /// Blocks adult sites that an allowlist names. `file` is the list `AdultDomains` reads.
    public mutating func closeAdultSites(listedIn file: URL?) {
        guard blocksAdultContent, isAllowListActive, !allowedDomains.isEmpty else { return }
        allowedDomains.subtract(AdultDomains.matches(for: allowedDomains, in: file))
    }

    /// The part the firewall handles, so a change to apps or keywords does not reload its rules.
    public var firewallTargets: EnforcementTargets {
        EnforcementTargets(blockedDomains: blockedDomains, allowedDomains: allowedDomains, isAllowListActive: isAllowListActive,
                           blocksAdultContent: blocksAdultContent)
    }
}

/// Facts about sites that the address of the site alone does not tell.
public enum SiteCatalog {
    /// Google signs people in through accounts.youtube.com, so blocking it locks them out of Gmail, Docs, and Meet.
    /// The iPhone's web filter cannot leave it open while youtube.com is blocked.
    /// `NetworkClock` reads the time from the other two.
    public static let neverBlocked: Set<String> = ["accounts.youtube.com", "captive.apple.com", "www.gstatic.com"]

    /// Safari loads pages through iCloud Private Relay, which gets around the hosts file and the firewall. It turns itself off
    /// when it cannot reach these names. Never add `mask-api.icloud.com`: it answers from the same addresses as iCloud Drive,
    /// CloudKit, and sign-in, so the firewall would block them too.
    public static let privateRelayHosts: Set<String> = ["mask.icloud.com", "mask-h2.icloud.com", "mask.apple-dns.net"]

    private static let googleSites: Set<String> = [
        "youtube.com", "youtu.be", "youtube-nocookie.com", "youtubeeducation.com", "youtubekids.com", "ytimg.com", "googlevideo.com",
        "google.com", "gmail.com", "googlemail.com", "googleapis.com", "gstatic.com", "googleusercontent.com",
        "blogger.com", "blogspot.com", "goo.gl", "withgoogle.com", "android.com", "chrome.com"
    ]

    /// Google answers for these names from one pool of addresses, so any address that serves YouTube also
    /// serves Docs, Meet, and sign-in. They can only be blocked by name.
    public static func isServedByGoogle(_ domain: String) -> Bool {
        if googleSites.contains(where: { matches(domain, site: $0) }) { return true }
        // Country domains: google.de, google.co.uk.
        return domain.range(of: #"(^|\.)google\.([a-z]{2}|com?\.[a-z]{2})$"#, options: .regularExpression) != nil
    }

    public static func isYouTube(_ domain: String) -> Bool {
        sites(blocking: "youtube.com").contains { matches(domain, site: $0) }
    }

    /// True when `host` is `site` or one of its subdomains.
    public static func matches(_ host: String, site: String) -> Bool {
        host == site || host.hasSuffix("." + site)
    }

    private static let sisterSites: [[String]] = [
        ["youtube.com", "youtu.be", "youtube-nocookie.com", "youtubeeducation.com", "youtubekids.com", "youtube.googleapis.com"],
        ["twitter.com", "x.com"],
        ["facebook.com", "fb.com"],
        ["reddit.com", "redd.it"],
        ["instagram.com", "instagr.am"],
        ["threads.com", "threads.net"]
    ]

    /// Sites that show the same content under another name.
    public static func sites(blocking domain: String) -> [String] {
        sisterSites.first { $0.contains(domain) } ?? [domain]
    }

    /// `/etc/hosts` has no wildcards, so the subdomains people use to get around a block are listed by name.
    private static let subdomains: [String: [String]] = [
        "youtube.com": ["m", "music", "tv", "gaming", "studio"],
        "reddit.com": ["old", "new", "sh", "np", "m", "i", "amp"],
        "redd.it": ["i", "v"],
        "facebook.com": ["m", "web", "mbasic", "touch", "mobile"],
        "twitter.com": ["mobile", "m"],
        "x.com": ["mobile", "m"],
        "tiktok.com": ["m", "vm", "vt"],
        "twitch.tv": ["m", "player", "clips"],
        "pinterest.com": ["i"],
        "tumblr.com": ["m"],
        "vk.com": ["m"],
        "9gag.com": ["m"],
        "discord.com": ["canary", "ptb"]
    ]

    /// Screen Time silently stops filtering when a list is longer than this.
    public static let screenTimeLimit = 50

    /// Entries for the Screen Time web filter, which covers subdomains by itself. The ones it already holds come first, or adding
    /// sites to a locked block could push out the ones it blocks. Then come sites the user listed, the `picked` websites the
    /// caller adds as Screen Time tokens, and sister sites.
    /// `youtube.com` also covers accounts.youtube.com, which Google sign-in uses. No narrower entry closes YouTube's desktop
    /// home page, and videos play from it.
    public static func screenTimeDomains(blocking domains: Set<String>, keeping held: [String] = [],
                                         leavingRoomFor picked: Int = 0) -> (domains: [String], skipped: Int) {
        let listed = domains.subtracting(neverBlocked)
        let sisters = Set(listed.flatMap(sites(blocking:))).subtracting(listed)
        let kept = held.filter { listed.contains($0) || sisters.contains($0) }
        let entries = (kept + listed.subtracting(kept).sorted()).prefix(screenTimeLimit)
        let room = max(0, screenTimeLimit - entries.count - picked)
        return (Array(entries + sisters.subtracting(kept).sorted().prefix(room)), listed.subtracting(entries).count)
    }

    /// Domains the Screen Time web filter leaves open. Each one opens its subdomains too, with or without `www.`, and iOS
    /// ignores every list of blocked sites while only some sites are open. So an allowed site stays closed while a
    /// blocklist covers one of its subdomains.
    public static func screenTimeDomains(allowing domains: Set<String>, blocking blocked: Set<String>) -> [String] {
        let blocked = blocked.subtracting(neverBlocked).flatMap(sites(blocking:))
        let open = domains.sorted().filter { site in !blocked.contains { matches($0, site: site) } }
        return Array(open.prefix(screenTimeLimit))
    }

    public static func hostNames(blocking domain: String) -> Set<String> {
        var names = Set<String>()
        for site in sites(blocking: domain) {
            names.insert(site)
            if !site.hasPrefix("www.") { names.insert("www." + site) }
            for prefix in subdomains[site] ?? [] { names.insert("\(prefix).\(site)") }
        }
        return names.subtracting(neverBlocked)
    }
}
