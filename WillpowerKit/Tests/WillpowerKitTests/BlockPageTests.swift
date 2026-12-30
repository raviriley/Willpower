import Foundation
import Testing
@testable import WillpowerKit

struct BlockPageTests {
    private let file = URL(filePath: "/Applications/My Apps/Willpower.app/Contents/Resources/blocked.html")

    @Test(arguments: [TabRules.Reason.site("reddit.com"), .keyword("50% off & more"), .keyword("café"), .adultContent],
          ["https://www.reddit.com/r/all?a=1&b=c+d%20e#top", "https://example.com/&ended", #"https://example.com/"\"#])
    func addressKeepsReasonAndWebsite(reason: TabRules.Reason, origin: String) throws {
        let page = BlockPage(reason: reason, origin: origin)
        let address = try #require(page.address(file: file)).absoluteString
        #expect(address.hasPrefix(file.absoluteString + "#"))
        #expect(!address.contains("+") && !address.contains("\"") && !address.contains("\\"))
        #expect(BlockPage(address: address, file: file) == page)
        let ended = try #require(page.address(file: file, hasEnded: true)).absoluteString
        #expect(ended == address + "&ended")
        #expect(BlockPage(address: ended, file: file) == nil)
    }

    @Test func otherAddressesAreNotTheBlockPage() {
        let path = file.absoluteString
        #expect(BlockPage(address: path, file: file) == nil)
        // Earlier builds of 2.0 did not say where the tab came from.
        #expect(BlockPage(address: path + "#site=reddit.com", file: file) == nil)
        #expect(BlockPage(address: path + "#from=https%3A%2F%2Freddit.com", file: file) == nil)
        #expect(BlockPage(address: "file:///tmp/blocked.html#site=reddit.com&from=https%3A%2F%2Freddit.com", file: file) == nil)
        #expect(BlockPage(address: "https://example.com/#site=reddit.com&from=https%3A%2F%2Freddit.com", file: file) == nil)
        #expect(BlockPage(address: "", file: file) == nil)
    }

    @Test func aTabStaysWhileAnythingBlocksItsWebsite() {
        let reddit = BlockPage(reason: .site("reddit.com"), origin: "https://old.reddit.com/r/all")
        #expect(TabRules(targets: EnforcementTargets(blockedDomains: ["reddit.com"])).covers(reddit))
        #expect(TabRules(targets: EnforcementTargets(keywords: ["reddit"])).covers(reddit))
        #expect(!TabRules(targets: EnforcementTargets(blockedDomains: ["x.com"], keywords: ["cricket"])).covers(reddit))
        #expect(!TabRules(targets: EnforcementTargets()).covers(reddit))
    }

    @Test func aKeywordFromTheTitleKeepsTheTab() {
        // Without this, the tab would go back and be blocked again without end.
        let page = BlockPage(reason: .keyword("world cup"), origin: "https://video.com/watch?v=1")
        #expect(TabRules(targets: EnforcementTargets(keywords: ["world cup"])).covers(page))
        #expect(!TabRules(targets: EnforcementTargets(keywords: ["cricket"])).covers(page))
    }

    @Test func anAllowlistKeepsTabsOfOtherWebsites() {
        let rules = TabRules(targets: EnforcementTargets(allowedDomains: ["github.com"], isAllowListActive: true))
        #expect(rules.covers(BlockPage(reason: .site("reddit.com"), origin: "https://reddit.com/")))
        #expect(!rules.covers(BlockPage(reason: .site("github.com"), origin: "https://gist.github.com/1")))
    }

    @Test func adultSitesKeepTheTab() {
        let page = BlockPage(reason: .adultContent, origin: "https://www.adult.example/")
        #expect(TabRules(targets: EnforcementTargets(blocksAdultContent: true), adultDomains: ["adult.example"]).covers(page))
        #expect(!TabRules(targets: EnforcementTargets(), adultDomains: ["adult.example"]).covers(page))
    }

    #if os(macOS)
    @Test func aWebsiteCannotAddToAScript() {
        #expect(BrowserMonitor.Browser.quoted(#"a" & (do shell script "x") & "\"#) == #""a\" & (do shell script \"x\") & \"\\""#)
    }

    @Test func readsTheTabsAScriptFound() {
        let tab = BrowserMonitor.FoundTab(line: "2 14 file:///a b.html#site=x.com")
        #expect(tab?.window == 2 && tab?.index == 14 && tab?.address == "file:///a b.html#site=x.com")
        #expect(BrowserMonitor.FoundTab(line: "") == nil)
        #expect(BrowserMonitor.FoundTab(line: "2 x file:///") == nil)
    }
    #endif
}
