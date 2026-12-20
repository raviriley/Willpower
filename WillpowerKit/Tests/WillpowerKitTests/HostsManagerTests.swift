import Testing
@testable import WillpowerKit

struct HostsManagerTests {
    private let block = "## WILLPOWER-START\n127.0.0.1 example.com\n## WILLPOWER-END\n"

    @Test func removesTheSectionAndKeepsUserLines() {
        #expect(HostsManager.removingWillpowerSection(from: "127.0.0.1 localhost\n\n" + block) == "127.0.0.1 localhost\n")
        #expect(HostsManager.removingWillpowerSection(from: "a\n" + block + "b\n") == "a\nb\n")
    }

    @Test func strayMarkersFromHandEditsDoNotCrashOrEatUserLines() {
        let endFirst = "## WILLPOWER-END\n10.0.0.1 nas\n" + block
        #expect(HostsManager.removingWillpowerSection(from: endFirst) == "## WILLPOWER-END\n10.0.0.1 nas\n")
        let startOnly = "a\n## WILLPOWER-START\n10.0.0.1 nas\n"
        #expect(HostsManager.removingWillpowerSection(from: startOnly) == "a\n10.0.0.1 nas\n")
    }

    @Test func crlfMarkersAreStillRecognized() {
        let crlf = "a\r\n\r\n## WILLPOWER-START\r\n127.0.0.1 example.com\r\n## WILLPOWER-END\r\nb\r\n"
        #expect(HostsManager.removingWillpowerSection(from: crlf) == "a\r\nb\r\n")
    }
}
