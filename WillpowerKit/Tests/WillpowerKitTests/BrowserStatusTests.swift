import CoreServices
import Foundation
import Testing
@testable import WillpowerKit

struct BrowserStatusTests {
    private let safari = "com.apple.Safari"
    private let chrome = "com.google.Chrome"
    private let closed = OSStatus(procNotFound)
    private let denied = OSStatus(errAEEventNotPermitted)

    /// Each test gets its own empty preferences, removed afterwards.
    private func withMemory(_ body: (BrowserAccessMemory) -> Void) throws {
        let suite = "BrowserStatusTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        body(BrowserAccessMemory(defaults: defaults))
    }

    @Test(arguments: [
        (noErr, BrowserAccess.allowed),
        (OSStatus(errAEEventNotPermitted), .denied),
        (OSStatus(errAEEventWouldRequireUserConsent), .notAskedYet),
    ])
    func closedBrowserKeepsItsLastAnswer(reply: OSStatus, access: BrowserAccess) throws {
        try withMemory { memory in
            #expect(memory.status(of: safari, reply: reply) == BrowserStatus(isRunning: true, access: access))
            #expect(memory.status(of: safari, reply: closed) == BrowserStatus(isRunning: false, access: access))
        }
    }

    @Test func closedBrowserNeverSeenOpenHasNoAnswer() throws {
        try withMemory { memory in
            _ = memory.status(of: chrome, reply: noErr)
            #expect(memory.status(of: safari, reply: closed) == BrowserStatus(isRunning: false, access: nil))
        }
    }

    @Test func newAnswerReplacesTheOldOne() throws {
        try withMemory { memory in
            _ = memory.status(of: safari, reply: noErr)
            _ = memory.status(of: safari, reply: denied)
            #expect(memory.status(of: safari, reply: closed).access == .denied)
            _ = memory.status(of: safari, reply: noErr)
            #expect(memory.status(of: safari, reply: closed).access == .allowed)
        }
    }

    @Test func unexpectedReplyKeepsTheLastAnswer() throws {
        try withMemory { memory in
            _ = memory.status(of: safari, reply: noErr)
            #expect(memory.status(of: safari, reply: -1712) == BrowserStatus(isRunning: true, access: .allowed))
        }
    }

    @Test func tabsAreReadOnlyInOpenAllowedBrowsers() {
        #expect(BrowserStatus(isRunning: true, access: .allowed).canReadTabs)
        #expect(!BrowserStatus(isRunning: false, access: .allowed).canReadTabs)
        #expect(!BrowserStatus(isRunning: true, access: .notAskedYet).canReadTabs)
        #expect(!BrowserStatus(isRunning: true, access: nil).canReadTabs)
    }
}
