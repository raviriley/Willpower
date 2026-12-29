import Foundation

/// Decides whether a browser tab shows something a running block covers.
///
/// This layer sees what the hosts file cannot: every subdomain, keywords, and pages loaded through a VPN or proxy.
public struct TabRules: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        case site(String)
        case keyword(String)
        case adultContent
    }

    public static let minimumKeywordLength = 3

    private let sites: Set<String>
    private let keywords: [String]
    private let adultDomains: Set<String>
    /// The only websites that open while an allowlist runs. The firewall closes the others, not these rules.
    private let allowedSites: Set<String>?

    public init(targets: EnforcementTargets, adultDomains: Set<String> = []) {
        sites = Set(targets.blockedDomains.flatMap(SiteCatalog.sites(blocking:)))
        keywords = targets.keywords.map(Self.words).filter { $0.count >= Self.minimumKeywordLength }.sorted()
        self.adultDomains = targets.blocksAdultContent ? adultDomains : []
        allowedSites = targets.isAllowListActive ? targets.allowedDomains : nil
    }

    public var isEmpty: Bool { sites.isEmpty && keywords.isEmpty && adultDomains.isEmpty }
    public var hasKeywords: Bool { !keywords.isEmpty }

    public func reason(toBlock address: String, title: String = "") -> Reason? {
        guard let components = URLComponents(string: address), ["http", "https"].contains(components.scheme?.lowercased()),
              var host = components.host?.lowercased() else { return nil }
        while host.hasSuffix(".") { host.removeLast() }
        guard !SiteCatalog.neverBlocked.contains(host) else { return nil }

        var site = Substring(host)
        while true {
            if sites.contains(String(site)) { return .site(String(site)) }
            if adultDomains.contains(String(site)) { return .adultContent }
            guard let dot = site.firstIndex(of: ".") else { break }
            site = site[site.index(after: dot)...]
        }

        guard !keywords.isEmpty else { return nil }
        let text = Self.words(address.removingPercentEncoding ?? address) + " " + Self.words(title)
        return keywords.first { text.contains($0) }.map(Reason.keyword)
    }

    /// Whether a tab that shows the block page has to stay on it.
    public func covers(_ page: BlockPage) -> Bool {
        if reason(toBlock: page.origin) != nil { return true }
        // The keyword may have been in the title, which the address does not have.
        if case .keyword(let keyword) = page.reason, keywords.contains(keyword) { return true }
        guard let allowedSites else { return false }
        guard let host = URLComponents(string: page.origin)?.host?.lowercased() else { return true }
        return !allowedSites.contains { SiteCatalog.matches(host, site: $0) }
    }

    /// Lowercases and turns separators into single spaces, so "world cup" matches "world-cup" and "world+cup".
    static func words(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet(charactersIn: "-_+./?&=#:").union(.whitespacesAndNewlines))
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

public enum KeywordParser {
    /// Splits pasted text into keywords and drops ones too short to mean anything.
    public static func keywords(in input: String, existing: [String]) -> [String] {
        var seen = Set(existing)
        return input.split(whereSeparator: { ",;\n".contains($0) })
            .map { TabRules.words(String($0)) }
            .filter { $0.count >= TabRules.minimumKeywordLength && seen.insert($0).inserted }
    }
}
