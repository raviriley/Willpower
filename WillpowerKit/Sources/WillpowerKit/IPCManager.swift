#if os(macOS)
import Foundation
import Darwin
import os.log

private let logger = WillpowerLogger.ipc

public enum IPCRole: String, Sendable {
    case app
    case daemon
}

public struct CommandHandle: Sendable {
    fileprivate let filename: String
}

/// App Groups were removed because macOS macl (Mandatory Access Control Label)
/// blocks root daemon access to user's App Groups container.
public final class IPCManager: @unchecked Sendable {

    private static let adminGroupID: UInt32 = 80

    public static let ipcDirectory = "/Library/Application Support/Willpower/ipc"

    public let baseDirectory: String
    private var stateFile: String { baseDirectory + "/state.json" }
    private var stateBackupFile: String { baseDirectory + "/state.json.backup" }
    private var commandsDirectory: String { baseDirectory + "/commands" }
    private var heartbeatFile: String { baseDirectory + "/heartbeat" }
    /// The daemon's own copy, in a folder only root can open. Administrators can replace files in the IPC
    /// folder without a password, so a state.json swapped before a restart must not end a block.
    public var privateDirectory: String { (baseDirectory as NSString).deletingLastPathComponent + "/private" }
    private var privateStateFile: String { privateDirectory + "/state.json" }

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let fileManager = FileManager.default
    private let role: IPCRole
    private let commandClockLock = NSLock()
    private var lastCommandMilliseconds: Int64 = 0
    private let acknowledgedLock = NSLock()
    private var undeletedCommands: Set<String> = []

    public var isAvailable: Bool {
        return fileManager.fileExists(atPath: baseDirectory) ||
               fileManager.isWritableFile(atPath: (baseDirectory as NSString).deletingLastPathComponent)
    }

    public init(role: IPCRole = .app, baseDirectory: String = IPCManager.ipcDirectory) {
        self.role = role
        self.baseDirectory = baseDirectory
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()

        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601

        ensureIPCDirectory()
        if role == .daemon {
            // Daemons from before 1.0.0 created these folders world-writable.
            let parentPath = (baseDirectory as NSString).deletingLastPathComponent
            for (path, mode) in [(parentPath, 0o750), (baseDirectory, 0o770)] {
                try? fileManager.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
                try? fileManager.setAttributes([.groupOwnerAccountID: Self.adminGroupID], ofItemAtPath: path)
            }
            if fileManager.fileExists(atPath: privateDirectory) {
                try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: privateDirectory)
            }
        }
        do {
            try ensureCommandsDirectory()
            if role == .daemon {
                let legacyPath = baseDirectory + "/commands.json"
                if fileManager.fileExists(atPath: legacyPath) {
                    let data = try Data(contentsOf: URL(fileURLWithPath: legacyPath))
                    let wrappers: [CommandWrapper]
                    do {
                        wrappers = try decoder.decode([CommandWrapper].self, from: data)
                    } catch is DecodingError {
                        logger.error("Removing undecodable legacy command queue")
                        wrappers = []
                    }
                    var lastMilliseconds: Int64 = 0
                    let ordered = wrappers.enumerated()
                        .sorted { ($0.element.timestamp, $0.offset) < ($1.element.timestamp, $1.offset) }
                        .map(\.element)
                    for wrapper in ordered {
                        let milliseconds = max(Int64(wrapper.timestamp.timeIntervalSince1970 * 1_000),
                                               lastMilliseconds + 1)
                        lastMilliseconds = milliseconds
                        let filename = "\(milliseconds)-\(wrapper.id.uuidString).json"
                        try writeAtomically(encoder.encode(wrapper), to: commandsDirectory + "/" + filename,
                                    permissions: 0o660)
                    }
                    if unlink(legacyPath) != 0 && errno != ENOENT {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                }
            }
        } catch {
            logger.error("Cannot initialize command queue: \(error.localizedDescription)")
        }
    }

    private func ensureIPCDirectory() {
        let path = baseDirectory

        let parentPath = (path as NSString).deletingLastPathComponent
        if !fileManager.fileExists(atPath: parentPath) {
            try? fileManager.createDirectory(atPath: parentPath, withIntermediateDirectories: true)
            try? fileManager.setAttributes([.posixPermissions: 0o750], ofItemAtPath: parentPath)
            if role == .daemon {
                try? fileManager.setAttributes([.groupOwnerAccountID: Self.adminGroupID], ofItemAtPath: parentPath)
            }
        }

        if !fileManager.fileExists(atPath: path) {
            try? fileManager.createDirectory(atPath: path, withIntermediateDirectories: true)
            try? fileManager.setAttributes([.posixPermissions: 0o770], ofItemAtPath: path)
            if role == .daemon {
                try? fileManager.setAttributes([.groupOwnerAccountID: Self.adminGroupID], ofItemAtPath: path)
            }
            logger.info("Created IPC directory: \(path)")
        }
    }

    private func ensureCommandsDirectory() throws {
        // Administrators can replace this folder with a link, which would open the folder it points to.
        var info = stat()
        if role == .daemon, lstat(commandsDirectory, &info) == 0, info.st_mode & S_IFMT != S_IFDIR {
            logger.error("Removing a commands folder that is not a folder")
            guard unlink(commandsDirectory) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        try fileManager.createDirectory(atPath: commandsDirectory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o770])
        if role == .daemon {
            try fileManager.setAttributes([.posixPermissions: 0o770,
                                           .groupOwnerAccountID: Self.adminGroupID],
                                          ofItemAtPath: commandsDirectory)
        }
    }

    private func writeAtomically(_ data: Data, to path: String, permissions: Int) throws {
        let temporaryPath = (path as NSString).deletingLastPathComponent + "/." + UUID().uuidString
        defer { try? fileManager.removeItem(atPath: temporaryPath) }
        try data.write(to: URL(fileURLWithPath: temporaryPath), options: .withoutOverwriting)
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: permissions]
        if role == .daemon { attributes[.groupOwnerAccountID] = Self.adminGroupID }
        try fileManager.setAttributes(attributes, ofItemAtPath: temporaryPath)
        guard rename(temporaryPath, path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    public func saveState(_ state: WillpowerState, backupFirst: Bool = false) throws {
        let data = try encoder.encode(state)

        ensureIPCDirectory()

        if backupFirst {
            backupCurrentState()
        }

        if role == .daemon {
            try fileManager.createDirectory(atPath: privateDirectory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
            try writeAtomically(data, to: privateStateFile, permissions: 0o600)
        }
        try writeAtomically(data, to: stateFile, permissions: 0o640)
    }

    private func backupCurrentState() {
        // Administrators can replace `state.json` with a link to a file that only root may read.
        let source = role == .daemon ? privateStateFile : stateFile
        guard fileManager.fileExists(atPath: source) else { return }

        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: source))
            try writeAtomically(data, to: stateBackupFile, permissions: 0o640)
        } catch {
            logger.warning("Failed to backup state: \(error.localizedDescription)")
        }
    }

    /// Falls back to backup file if main state file is corrupted
    public func loadState() throws -> WillpowerState? {
        if role == .daemon, let state = try? loadStateFromFile(privateStateFile) { return state }
        do {
            if let state = try loadStateFromFile(stateFile) { return state }
        } catch {
            logger.error("Cannot decode state.json: \(error)")
        }

        if fileManager.fileExists(atPath: stateBackupFile) {
            logger.warning("Main state file corrupted or missing, attempting recovery from backup")
            if let backupState = try? loadStateFromFile(stateBackupFile) {
                logger.info("Successfully recovered state from backup")
                if role == .daemon { try? restoreFromBackup() }
                return backupState
            }
            logger.error("Backup file also corrupted, state recovery failed")
        }

        return nil
    }

    private func loadStateFromFile(_ path: String) throws -> WillpowerState? {
        let url = URL(fileURLWithPath: path)
        guard fileManager.fileExists(atPath: path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try decoder.decode(WillpowerState.self, from: data)
    }

    private func restoreFromBackup() throws {
        guard fileManager.fileExists(atPath: stateBackupFile) else { return }

        let data = try Data(contentsOf: URL(fileURLWithPath: stateBackupFile))
        try writeAtomically(data, to: stateFile, permissions: 0o640)
        logger.info("Restored state.json from backup")
    }

    /// Attempts recovery from backup before falling back to default
    public func loadStateOrDefault() -> WillpowerState {
        do {
            return try loadState() ?? WillpowerState()
        } catch {
            logger.error("Error loading state: \(error.localizedDescription). Returning default.")
            return WillpowerState()
        }
    }

    public func queueCommand(_ command: DaemonCommand) throws {
        let wrapper = CommandWrapper(command: command)
        let data = try encoder.encode(wrapper)
        try ensureCommandsDirectory()
        let milliseconds = commandClockLock.withLock {
            lastCommandMilliseconds = max(Int64(Date().timeIntervalSince1970 * 1_000),
                                          lastCommandMilliseconds + 1)
            return lastCommandMilliseconds
        }
        let filename = "\(milliseconds)-\(wrapper.id.uuidString).json"
        try writeAtomically(data, to: commandsDirectory + "/" + filename, permissions: 0o660)
    }

    /// Load each published command independently. The daemon is the sole consumer.
    /// A command whose file could not be deleted is never returned again.
    public func loadPendingCommands() throws -> [(wrapper: CommandWrapper, handle: CommandHandle)] {
        if role == .daemon { try ensureCommandsDirectory() }
        let filenames = try fileManager.contentsOfDirectory(atPath: commandsDirectory)
            .filter { !$0.hasPrefix(".") }.sorted()
        let undeleted = acknowledgedLock.withLock {
            undeletedCommands.formIntersection(filenames)
            return undeletedCommands
        }
        var pending: [(wrapper: CommandWrapper, handle: CommandHandle)] = []
        for filename in filenames {
            let handle = CommandHandle(filename: filename)
            if undeleted.contains(filename) {
                markCommandProcessed(handle)
                continue
            }
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: commandsDirectory + "/" + filename))
                let wrapper = try decoder.decode(CommandWrapper.self, from: data)
                pending.append((wrapper, handle))
            } catch is DecodingError {
                logger.error("Removing undecodable command: \(filename)")
                markCommandProcessed(handle)
            } catch {
                logger.error("Cannot read command \(filename): \(error.localizedDescription)")
            }
        }
        return pending
    }

    /// Remove only this command. Repeated acknowledgements are harmless.
    /// If the file cannot be deleted, later loads skip it and retry the delete.
    public func markCommandProcessed(_ handle: CommandHandle) {
        let path = commandsDirectory + "/" + handle.filename
        let error = unlink(path) == 0 ? 0 : errno
        let deleted = error == 0 || error == ENOENT
        acknowledgedLock.withLock {
            if deleted {
                undeletedCommands.remove(handle.filename)
            } else if undeletedCommands.insert(handle.filename).inserted {
                logger.error("Cannot delete processed command \(handle.filename): \(String(cString: strerror(error)))")
            }
        }
    }

    public func updateDaemonHeartbeat() {
        let timestamp = Date().timeIntervalSince1970

        ensureIPCDirectory()
        let timestampString = String(timestamp)
        do {
            try writeAtomically(Data(timestampString.utf8), to: heartbeatFile, permissions: 0o640)
        } catch {
            logger.error("Cannot write heartbeat: \(error.localizedDescription)")
        }
    }

    public func isDaemonAlive(threshold: TimeInterval = 15.0) -> Bool {
        if fileManager.fileExists(atPath: heartbeatFile),
           let contents = try? String(contentsOfFile: heartbeatFile, encoding: .utf8),
           let timestamp = TimeInterval(contents) {
            return Date().timeIntervalSince1970 - timestamp < threshold
        }
        return false
    }

    public func lastDaemonHeartbeat() -> Date? {
        if fileManager.fileExists(atPath: heartbeatFile),
           let contents = try? String(contentsOfFile: heartbeatFile, encoding: .utf8),
           let timestamp = TimeInterval(contents) {
            return Date(timeIntervalSince1970: timestamp)
        }
        return nil
    }

    public func activateBlocklist(
        _ blocklistId: UUID,
        trigger: TriggerConfig? = nil,
        isLocked: Bool = true,
        isLocalOnly: Bool = false
    ) throws {
        try queueCommand(.activateBlocklist(blocklistId: blocklistId, trigger: trigger, isLocked: isLocked, isLocalOnly: isLocalOnly))
    }

    public func extendBlock(_ blocklistId: UUID, until: Date) throws {
        try queueCommand(.extendBlock(blocklistId: blocklistId, until: until))
    }

    public func deactivateBlocklist(_ blocklistId: UUID) throws {
        try queueCommand(.deactivateBlocklist(blocklistId: blocklistId))
    }

    public func updateBlocklists(_ blocklists: [BlocklistConfig]) throws {
        try queueCommand(.updateBlocklists(blocklists))
    }

    public func reportVisit(patternId: UUID, url: String) throws {
        try queueCommand(.reportVisit(patternId: patternId, url: url))
    }

    public func updateIndependentTriggers(_ triggers: [IndependentTrigger]) throws {
        try queueCommand(.updateIndependentTriggers(triggers))
    }

    public func deleteIndependentTrigger(triggerId: UUID) throws {
        try queueCommand(.deleteIndependentTrigger(triggerId: triggerId))
    }

    public func updateDailyResetTime(hour: Int, minute: Int) throws {
        try queueCommand(.updateDailyResetTime(hour: hour, minute: minute))
    }
}
#endif
