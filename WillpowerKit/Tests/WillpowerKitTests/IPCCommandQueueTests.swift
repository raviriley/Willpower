import Foundation
import Testing
import WillpowerKit

struct IPCCommandQueueTests {
    private func withQueue(_ body: (String, IPCManager, IPCManager) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPCCommandQueueTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let base = directory.appendingPathComponent("ipc").path
        let app = IPCManager(role: .app, baseDirectory: base)
        let daemon = IPCManager(role: .daemon, baseDirectory: base)
        try await body(base, app, daemon)
    }

    private func commandID(_ wrapper: CommandWrapper) throws -> UUID {
        guard case let .deactivateBlocklist(id) = wrapper.command else {
            throw UnexpectedCommand()
        }
        return id
    }

    private struct UnexpectedCommand: Error {}

    @Test func extensionCommandRoundTrip() async throws {
        try await withQueue { _, app, daemon in
            let id = UUID()
            let until = Date(timeIntervalSince1970: 1_800_000_000.3)
            try app.extendBlock(id, until: until)
            let decoded = try #require(daemon.loadPendingCommands().first?.wrapper)
            guard case .extendBlock(let decodedId, let decodedUntil) = decoded.command else {
                Issue.record("Expected extendBlock command")
                return
            }
            #expect(decodedId == id)
            #expect(decodedUntil == Date(timeIntervalSince1970: floor(until.timeIntervalSince1970)))
        }
    }

    @Test func commandsLoadInQueuedOrder() async throws {
        try await withQueue { _, app, daemon in
            let ids = (0..<100).map { _ in UUID() }
            for id in ids {
                try app.queueCommand(.deactivateBlocklist(blocklistId: id))
            }
            let pending = try daemon.loadPendingCommands()
            #expect(try pending.map { try commandID($0.wrapper) } == ids)
        }
    }

    @Test func processingSnapshotDoesNotRemoveNewCommands() async throws {
        try await withQueue { _, app, daemon in
            let first = UUID()
            let second = UUID()
            try app.queueCommand(.deactivateBlocklist(blocklistId: first))
            let pending = try #require(daemon.loadPendingCommands().first)
            try app.queueCommand(.deactivateBlocklist(blocklistId: second))
            daemon.markCommandProcessed(pending.handle)
            daemon.markCommandProcessed(pending.handle)
            #expect(try daemon.loadPendingCommands().map { try commandID($0.wrapper) } == [second])
            for command in try daemon.loadPendingCommands() {
                daemon.markCommandProcessed(command.handle)
            }
            #expect(try daemon.loadPendingCommands().isEmpty)
        }
    }

    @Test func corruptFileIsRemovedWithoutBlockingValidCommands() async throws {
        try await withQueue { path, app, daemon in
            let ids = [UUID(), UUID()]
            try app.queueCommand(.deactivateBlocklist(blocklistId: ids[0]))
            let corrupt = URL(fileURLWithPath: path).appendingPathComponent("commands/0-corrupt.json")
            try Data("not JSON".utf8).write(to: corrupt)
            let unpublished = URL(fileURLWithPath: path).appendingPathComponent("commands/.unpublished")
            try Data("partial JSON".utf8).write(to: unpublished)
            try app.queueCommand(.deactivateBlocklist(blocklistId: ids[1]))
            #expect(try daemon.loadPendingCommands().map { try commandID($0.wrapper) } == ids)
            #expect(!FileManager.default.fileExists(atPath: corrupt.path))
            #expect(FileManager.default.fileExists(atPath: unpublished.path))
        }
    }

    @Test func replacementCommandsAreNotDeduplicated() async throws {
        try await withQueue { _, app, daemon in
            try app.queueCommand(.updateBlocklists([]))
            try app.queueCommand(.updateBlocklists([]))
            try app.queueCommand(.updateIndependentTriggers([]))
            try app.queueCommand(.updateIndependentTriggers([]))
            #expect(try daemon.loadPendingCommands().count == 4)
        }
    }

    /// A command from the future was sent before the clock went back, so nobody can tell how long it waited.
    @Test func oldAndFutureCommandsAreStale() {
        let sent = Date(timeIntervalSince1970: 1_700_000_000)
        let command = CommandWrapper(command: .updateBlocklists([]), timestamp: sent)
        for age: TimeInterval in [-30, 0, 30] {
            #expect(!command.isStale(now: sent.addingTimeInterval(age)))
        }
        for age: TimeInterval in [-3_600, -31, 31, 3_600] {
            #expect(command.isStale(now: sent.addingTimeInterval(age)))
        }
    }

    @Test func stoppedHelperIsNotAliveAfterTheClockGoesBack() async throws {
        try await withQueue { path, app, daemon in
            #expect(!app.isDaemonAlive())
            daemon.updateDaemonHeartbeat()
            #expect(app.isDaemonAlive())
            let heartbeat = URL(fileURLWithPath: path).appendingPathComponent("heartbeat")
            for age: TimeInterval in [-3_600, 3_600] {
                try Data(String(Date().timeIntervalSince1970 - age).utf8).write(to: heartbeat)
                #expect(!app.isDaemonAlive())
            }
        }
    }

    @Test func daemonStartupMigratesLegacyQueue() async throws {
        try await withQueue { path, _, _ in
            let legacy = URL(fileURLWithPath: path).appendingPathComponent("commands.json")
            let ids = [UUID(), UUID()]
            let oldest = CommandWrapper(command: .deactivateBlocklist(blocklistId: ids[0]),
                                        timestamp: Date(timeIntervalSince1970: 1_700_000_000))
            let newest = CommandWrapper(command: .deactivateBlocklist(blocklistId: ids[1]),
                                        timestamp: Date(timeIntervalSince1970: 1_700_000_010))
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode([newest, oldest]).write(to: legacy)
            _ = IPCManager(role: .app, baseDirectory: path)
            #expect(FileManager.default.fileExists(atPath: legacy.path))

            let daemon = IPCManager(role: .daemon, baseDirectory: path)
            let pending = try daemon.loadPendingCommands()
            #expect(try pending.map { try commandID($0.wrapper) } == ids)
            #expect(pending.map { $0.wrapper.id } == [oldest.id, newest.id])
            #expect(pending.map { $0.wrapper.timestamp } == [oldest.timestamp, newest.timestamp])
            #expect(!FileManager.default.fileExists(atPath: legacy.path))

            let restarted = IPCManager(role: .daemon, baseDirectory: path)
            #expect(try restarted.loadPendingCommands().map { $0.wrapper.id } == [oldest.id, newest.id])
        }
    }

    @Test func undeletableCommandRunsOnceAndDoesNotBlockTheQueue() async throws {
        try await withQueue { path, app, daemon in
            let commands = URL(fileURLWithPath: path).appendingPathComponent("commands").path
            let stuck = UUID()
            let next = UUID()
            try app.queueCommand(.deactivateBlocklist(blocklistId: stuck))
            let pending = try #require(daemon.loadPendingCommands().first)

            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: commands)
            daemon.markCommandProcessed(pending.handle)
            #expect(try daemon.loadPendingCommands().isEmpty)

            try FileManager.default.setAttributes([.posixPermissions: 0o770], ofItemAtPath: commands)
            try app.queueCommand(.deactivateBlocklist(blocklistId: next))
            #expect(try daemon.loadPendingCommands().map { try commandID($0.wrapper) } == [next])
            #expect(try FileManager.default.contentsOfDirectory(atPath: commands).count == 1)
        }
    }

    @Test func daemonStartupClosesWorldWritableFolders() async throws {
        try await withQueue { path, _, _ in
            let parent = (path as NSString).deletingLastPathComponent
            for folder in [parent, path] {
                try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: folder)
            }
            _ = IPCManager(role: .daemon, baseDirectory: path)
            let mode = { (folder: String) in
                try FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions] as? Int
            }
            #expect(try mode(parent) == 0o750)
            #expect(try mode(path) == 0o770)
        }
    }

    @Test func sameSecondLegacyCommandsKeepTheirQueueOrder() async throws {
        try await withQueue { path, _, _ in
            let legacy = URL(fileURLWithPath: path).appendingPathComponent("commands.json")
            let second = Date(timeIntervalSince1970: 1_700_000_000)
            let wrappers = (0..<5).map { _ in
                CommandWrapper(command: .deactivateBlocklist(blocklistId: UUID()), timestamp: second)
            }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(wrappers).write(to: legacy)

            let daemon = IPCManager(role: .daemon, baseDirectory: path)
            #expect(try daemon.loadPendingCommands().map { $0.wrapper.id } == wrappers.map(\.id))
        }
    }

    @Test func daemonStartupRemovesUndecodableLegacyQueue() async throws {
        try await withQueue { path, app, _ in
            let legacy = URL(fileURLWithPath: path).appendingPathComponent("commands.json")
            try Data("not JSON".utf8).write(to: legacy)
            let daemon = IPCManager(role: .daemon, baseDirectory: path)
            #expect(!FileManager.default.fileExists(atPath: legacy.path))
            let id = UUID()
            try app.queueCommand(.deactivateBlocklist(blocklistId: id))
            #expect(try daemon.loadPendingCommands().map { try commandID($0.wrapper) } == [id])
        }
    }

    @Test func concurrentQueueAndDrainDeliversEveryIDExactlyOnce() async throws {
        try await withQueue { _, app, daemon in
            let ids = (0..<400).map { _ in UUID() }
            let received = try await withThrowingTaskGroup(of: [UUID].self) { group in
                for batch in 0..<4 {
                    let batchIDs = Array(ids[(batch * 100)..<((batch + 1) * 100)])
                    group.addTask {
                        for id in batchIDs {
                            try app.queueCommand(.deactivateBlocklist(blocklistId: id))
                            await Task.yield()
                        }
                        return []
                    }
                }
                group.addTask {
                    var received: [UUID] = []
                    let deadline = ContinuousClock.now + .seconds(10)
                    while received.count < ids.count && ContinuousClock.now < deadline {
                        for pending in try daemon.loadPendingCommands() {
                            received.append(try commandID(pending.wrapper))
                            daemon.markCommandProcessed(pending.handle)
                        }
                        try await Task.sleep(for: .milliseconds(1))
                    }
                    return received
                }
                var received: [UUID] = []
                for try await batch in group { received.append(contentsOf: batch) }
                return received
            }
            #expect(received.count == ids.count)
            #expect(Set(received) == Set(ids))
            #expect(try daemon.loadPendingCommands().isEmpty)
        }
    }
}
