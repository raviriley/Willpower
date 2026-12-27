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
        return names
    }

    /// Blocks adult sites that an allowlist names. `file` is the list `AdultDomains` reads.
    public mutating func closeAdultSites(listedIn file: URL?) {
        guard blocksAdultContent, isAllowListActive, !allowedDomains.isEmpty else { return }
        allowedDomains.subtract(AdultDomains.matches(for: allowedDomains, in: file))
    }

    /// The part the firewall handles, so a change to apps or keywords does not reload its rules.
    public var firewallTargets: EnforcementTargets {
        EnforcementTargets(blockedDomains: blockedDomains, allowedDomains: allowedDomains, isAllowListActive: isAllowListActive)
    }
}

/// Facts about sites that the address of the site alone does not tell.
public enum SiteCatalog {
    /// Google signs people in through accounts.youtube.com, so blocking it locks them out of Gmail, Docs, and Meet.
    /// `NetworkClock` reads the time from the other two.
    public static let neverBlocked: Set<String> = ["accounts.youtube.com", "captive.apple.com", "www.gstatic.com"]

    private static let googleSites: Set<String> = [
        "youtube.com", "youtu.be", "youtube-nocookie.com", "youtubekids.com", "ytimg.com", "googlevideo.com",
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
        ["youtube.com", "youtu.be", "youtube-nocookie.com"].contains { matches(domain, site: $0) }
    }

    /// True when `host` is `site` or one of its subdomains.
    public static func matches(_ host: String, site: String) -> Bool {
        host == site || host.hasSuffix("." + site)
    }

    private static let sisterSites: [[String]] = [
        ["youtube.com", "youtu.be", "youtube-nocookie.com"],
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

    /// The Screen Time web filter covers subdomains and ignores `www.`, so both `youtube.com` and `www.youtube.com` would
    /// cover accounts.youtube.com and lock people out of Google. No exception can undo that. These entries leave it open.
    /// iPhones get YouTube from `m.`. The paths are for its desktop pages. The desktop home page has no entry,
    /// and videos play from it. ARCHITECTURE.md explains why nothing closes it alone.
    private static let youTubeHosts = (subdomains["youtube.com"] ?? []).map { "\($0).youtube.com" }
    private static let youTubePages = ["watch", "shorts", "live", "results", "feed", "playlist", "@", "channel", "c", "user", "embed"]
        .map { "youtube.com/\($0)" }

    /// Entries for the Screen Time web filter. Sites the user listed come first, then YouTube's pages, then sister sites.
    public static func screenTimeDomains(blocking domains: Set<String>) -> (domains: [String], skipped: Int) {
        var seen = Set<String>()
        var sisters: [String] = []
        var listed: [String] = []
        for domain in domains.sorted() where !neverBlocked.contains(domain) {
            listed += domain == "youtube.com" ? youTubeHosts : [domain]
            sisters += sites(blocking: domain).filter { $0 != domain }.flatMap { $0 == "youtube.com" ? youTubeHosts : [$0] }
        }
        let pages = domains.contains { sites(blocking: $0).contains("youtube.com") } ? youTubePages : []
        listed = listed.filter { seen.insert($0).inserted }
        let others = (pages + sisters).filter { seen.insert($0).inserted }
        return (Array((listed + others).prefix(screenTimeLimit)), max(0, listed.count - screenTimeLimit))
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
