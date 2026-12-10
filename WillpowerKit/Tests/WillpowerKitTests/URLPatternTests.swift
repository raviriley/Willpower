import Testing
import WillpowerKit

struct URLPatternTests {
    @Test func plainPatternMatchesAnySubstringIgnoringCase() {
        let pattern = URLPattern(pattern: "YouTube.com/shorts", associatedDomain: "youtube.com")

        #expect(pattern.matches(url: "https://www.youtube.com/shorts/abc"))
        #expect(!pattern.matches(url: "https://www.youtube.com/watch?v=abc"))
    }

    @Test func regexPatternMatchesIgnoringCase() {
        let pattern = URLPattern(pattern: #"reddit\.com/r/(all|popular)"#, isRegex: true, associatedDomain: "reddit.com")

        #expect(pattern.matches(url: "https://www.Reddit.com/r/popular/"))
        #expect(!pattern.matches(url: "https://www.reddit.com/r/swift/"))
    }

    @Test func invalidRegexNeverMatches() {
        let pattern = URLPattern(pattern: "([unclosed", isRegex: true, associatedDomain: "example.com")

        #expect(!pattern.matches(url: "https://example.com/([unclosed"))
    }
}
