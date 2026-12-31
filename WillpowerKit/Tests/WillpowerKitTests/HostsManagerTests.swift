import Foundation
import os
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

    /// macOS waits up to 10 seconds for the relay at a loopback address, and iCloud pages in Safari wait with it.
    @Test func privateRelayNamesHaveNoLoopbackAddress() {
        let lines = HostsManager.section(names: SiteCatalog.privateRelayHosts.union(["a.com"]), adultDomains: []).split(separator: "\n")
        for host in SiteCatalog.privateRelayHosts {
            #expect(lines.filter { $0.hasSuffix(" \(host)") } == ["0.0.0.0 \(host)", ":: \(host)"])
        }
        #expect(lines.filter { $0.hasSuffix(" a.com") } == ["127.0.0.1 a.com", "0.0.0.0 a.com", "::1 a.com", ":: a.com"])
    }

    // MARK: Updates that fail at first

    private struct FlushError: Error {}

    /// Calls `update` on a file in a new folder. Each flush takes the next of `flushes` and fails when it is false or none is left.
    private final class Hosts {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let flushes: OSAllocatedUnfairLock<[Bool]>
        let manager: HostsManager
        var errors = 0

        init(flushes results: [Bool], hasFolder: Bool = true) throws {
            let flushes = OSAllocatedUnfairLock(initialState: results)
            self.flushes = flushes
            manager = HostsManager(path: folder.appending(path: "hosts").path, flush: {
                guard flushes.withLock({ $0.isEmpty ? false : $0.removeFirst() }) else { throw FlushError() }
            })
            if hasFolder { try createFolder() }
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func createFolder() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

        func update(blocksAdultContent: Bool = false) -> Bool {
            manager.update(names: ["mask.icloud.com"], blocksAdultContent: blocksAdultContent) { _ in errors += 1 }
        }
    }

    @Test func anUpdateThatWorksAtOnceIsNotLate() throws {
        let hosts = try Hosts(flushes: [true])
        #expect([hosts.update(), hosts.update()] == [false, false])
        #expect(hosts.errors == 0 && hosts.flushes.withLock { $0.isEmpty })
    }

    @Test func aFailedCacheFlushIsRetriedAndReportedOnce() throws {
        let hosts = try Hosts(flushes: [false, false, true])
        #expect([hosts.update(), hosts.update(), hosts.update(), hosts.update()] == [false, false, true, false])
        #expect(hosts.errors == 2 && hosts.flushes.withLock { $0.isEmpty })
    }

    @Test func aFailedWriteIsRetriedAndReportedOnce() throws {
        let hosts = try Hosts(flushes: [true], hasFolder: false)
        #expect(!hosts.update())
        #expect(hosts.errors == 1 && hosts.flushes.withLock { $0 } == [true])
        try hosts.createFolder()
        #expect([hosts.update(), hosts.update()] == [true, false])
        #expect(hosts.errors == 1 && hosts.flushes.withLock { $0.isEmpty })
    }

    /// The other names are written even when the list of adult websites is missing.
    @Test func aMissingAdultListDoesNotHideWhetherTheOtherNamesAreBlocked() throws {
        let working = try Hosts(flushes: [true])
        #expect([working.update(blocksAdultContent: true), working.update(blocksAdultContent: true)] == [false, false])
        #expect(working.errors == 2 && working.flushes.withLock { $0.isEmpty })
        #expect(try String(contentsOf: working.folder.appending(path: "hosts"), encoding: .utf8).contains("0.0.0.0 mask.icloud.com"))

        let failing = try Hosts(flushes: [false, true])
        let late = (1...3).map { _ in failing.update(blocksAdultContent: true) }
        #expect(late == [false, true, false])
        #expect(failing.errors == 4 && failing.flushes.withLock { $0.isEmpty })
    }
}
