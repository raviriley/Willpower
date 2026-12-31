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

    // MARK: Updates that fail at first

    private struct FlushError: Error {}

    private func inTemporaryFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    @Test func aFailedCacheFlushIsRetriedAndReportedOnce() throws {
        try inTemporaryFolder { folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let flushes = OSAllocatedUnfairLock(initialState: 0)
            let manager = HostsManager(path: folder.appending(path: "hosts").path, flush: {
                let count = flushes.withLock { $0 += 1; return $0 }
                if count == 1 { throw FlushError() }
            })
            #expect(throws: FlushError.self) { try manager.update(names: ["a.com"]) }
            #expect(try manager.update(names: ["a.com"]))
            #expect(try !manager.update(names: ["a.com"]))
            #expect(flushes.withLock { $0 } == 2)
        }
    }

    @Test func aFailedWriteIsRetriedAndReportedOnce() throws {
        try inTemporaryFolder { folder in
            let flushes = OSAllocatedUnfairLock(initialState: 0)
            let manager = HostsManager(path: folder.appending(path: "hosts").path, flush: { flushes.withLock { $0 += 1 } })
            #expect(throws: HostsManager.HostsError.self) { try manager.update(names: ["a.com"]) }
            #expect(flushes.withLock { $0 } == 0)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #expect(try manager.update(names: ["a.com"]))
            #expect(try !manager.update(names: ["a.com", "b.com"]))
            #expect(flushes.withLock { $0 } == 2)
        }
    }

    /// The other names are written even when the list of adult websites is missing.
    @Test func theCacheIsClearedWhenTheAdultListIsMissing() throws {
        try inTemporaryFolder { folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let flushes = OSAllocatedUnfairLock(initialState: 0)
            let path = folder.appending(path: "hosts").path
            let manager = HostsManager(path: path, flush: { flushes.withLock { $0 += 1 } })
            for _ in 1...2 {
                #expect(throws: HostsManager.HostsError.self) { try manager.update(names: ["mask.icloud.com"], blocksAdultContent: true) }
            }
            #expect(try String(contentsOfFile: path, encoding: .utf8).contains("127.0.0.1 mask.icloud.com"))
            #expect(flushes.withLock { $0 } == 1)
        }
    }
}
