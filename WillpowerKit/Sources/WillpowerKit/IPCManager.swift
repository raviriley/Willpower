//
//  IPCManager.swift
//  WillpowerKit
//
//  Created by Ravi Riley on 12/29/25.
//

import Foundation
import Darwin
import os.log

private let logger = WillpowerLogger.ipc

// MARK: - Role Enum

/// Role identifier for IPC participants
public enum IPCRole: String, Sendable {
    case app
    case daemon
}

/// Identifies a published command without exposing its file path.
public struct CommandHandle: Sendable {
    fileprivate let filename: String
}

/// Manages IPC between Willpower app and daemon
/// Uses file-based IPC at /Library/Application Support/Willpower/ipc/
/// with role-based permissions (admin group only)
///
/// Note: App Groups were removed because macOS macl (Mandatory Access Control Label)
/// blocks root daemon access to user's App Groups container.
/// TODO: Replace with XPC for more secure communication in a future release.
///
/// Thread Safety: Marked `@unchecked Sendable` because thread safety is guaranteed by:
/// - Immutable properties after initialization (encoder, decoder, role)
/// - FileManager operations are thread-safe
/// - Commands are published independently with atomic renames
/// - The command filename clock is protected by a lock
public final class IPCManager: @unchecked Sendable {

    // MARK: - Constants

    /// IPC subdirectory name

    /// Admin group ID for file ownership (used by daemon)
    private static let adminGroupID: UInt32 = 80  // 'admin' group on macOS

    // MARK: - IPC Paths (Computed)

    /// Base IPC directory
    ///
    /// Uses /Library/Application Support/Willpower/ipc/ which is accessible
    /// by both root (daemon) and user (app) processes.
    ///
    /// Security: Files are restricted to root:admin group with 0o640/0o660 permissions
    public static let ipcDirectory = "/Library/Application Support/Willpower/ipc"

    public let baseDirectory: String
    private var stateFile: String { baseDirectory + "/state.json" }
    private var stateBackupFile: String { baseDirectory + "/state.json.backup" }
    private var commandsDirectory: String { baseDirectory + "/commands" }
    private var heartbeatFile: String { baseDirectory + "/heartbeat" }

    // MARK: - Properties

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let fileManager = FileManager.default
    private let role: IPCRole
    private let commandClockLock = NSLock()
    private var lastCommandMilliseconds: Int64 = 0

    /// Whether IPC is available (directory exists or can be created)
    public var isAvailable: Bool {
        return fileManager.fileExists(atPath: baseDirectory) ||
               fileManager.isWritableFile(atPath: (baseDirectory as NSString).deletingLastPathComponent)
    }

    // MARK: - Initialization

    /// Initialize IPCManager with specified role
    /// - Parameter role: The role of this process (.app or .daemon)
    public init(role: IPCRole = .app, baseDirectory: String = IPCManager.ipcDirectory) {
        self.role = role
        self.baseDirectory = baseDirectory
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()

        // Use ISO8601 date encoding for consistency
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601

        // Ensure IPC directory exists
        ensureIPCDirectory()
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
                        try publish(encoder.encode(wrapper), to: commandsDirectory + "/" + filename,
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

    /// Ensure the IPC directory exists with appropriate permissions
    /// Uses /Library/Application Support which both root and user can access
    /// Permissions: root:admin ownership, 0o750 (parent) / 0o770 (ipc dir)
    private func ensureIPCDirectory() {
        let path = baseDirectory

        // Also ensure parent directory exists
        let parentPath = (path as NSString).deletingLastPathComponent
        if !fileManager.fileExists(atPath: parentPath) {
            try? fileManager.createDirectory(atPath: parentPath, withIntermediateDirectories: true)
            // 0o750: owner (root) rwx, group (admin) r-x, others ---
            try? fileManager.setAttributes([.posixPermissions: 0o750], ofItemAtPath: parentPath)
            // Set group to admin if we're running as daemon (root)
            if role == .daemon {
                try? fileManager.setAttributes([.groupOwnerAccountID: Self.adminGroupID], ofItemAtPath: parentPath)
            }
        }

        if !fileManager.fileExists(atPath: path) {
            try? fileManager.createDirectory(atPath: path, withIntermediateDirectories: true)
            // 0o770: owner (root) rwx, group (admin) rwx, others ---
            // Group needs write for app to publish commands
            try? fileManager.setAttributes([.posixPermissions: 0o770], ofItemAtPath: path)
            // Set group to admin if we're running as daemon (root)
            if role == .daemon {
                try? fileManager.setAttributes([.groupOwnerAccountID: Self.adminGroupID], ofItemAtPath: path)
            }
            logger.info("Created IPC directory: \(path)")
        }
    }

    private func ensureCommandsDirectory() throws {
        try fileManager.createDirectory(atPath: commandsDirectory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o770])
        if role == .daemon {
            try fileManager.setAttributes([.posixPermissions: 0o770,
                                           .groupOwnerAccountID: Self.adminGroupID],
                                          ofItemAtPath: commandsDirectory)
        }
    }

    /// Publish only after permissions are ready, so readers never see a root-only file.
    private func publish(_ data: Data, to path: String, permissions: Int) throws {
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

    // MARK: - State Management

    /// Save the current Willpower state (typically called by daemon)
    /// - Parameters:
    ///   - state: The state to save
    ///   - backupFirst: If true, backs up current state before writing. Use for configuration changes
    ///                  (blocklist/trigger create/update/delete) to ensure recovery is possible.
    public func saveState(_ state: WillpowerState, backupFirst: Bool = false) throws {
        let data = try encoder.encode(state)

        ensureIPCDirectory()

        // Only backup when configuration changes (not on every heartbeat/runtime update)
        if backupFirst {
            backupCurrentState()
        }

        try publish(data, to: stateFile, permissions: 0o640)
    }

    /// Backup current state.json to state.json.backup
    /// Called before configuration changes to ensure blocklist/trigger configs are never lost
    private func backupCurrentState() {
        guard fileManager.fileExists(atPath: stateFile) else { return }

        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: stateFile))
            try publish(data, to: stateBackupFile, permissions: 0o640)
        } catch {
            logger.warning("Failed to backup state: \(error.localizedDescription)")
        }
    }

    /// Load the current Willpower state
    /// Falls back to backup file if main state file is corrupted
    public func loadState() throws -> WillpowerState? {
        // Try loading main state file
        if let state = try? loadStateFromFile(stateFile) {
            return state
        }

        // Main file failed, try backup
        if fileManager.fileExists(atPath: stateBackupFile) {
            logger.warning("Main state file corrupted or missing, attempting recovery from backup")
            if let backupState = try? loadStateFromFile(stateBackupFile) {
                logger.info("Successfully recovered state from backup")
                // Restore backup to main file
                if role == .daemon { try? restoreFromBackup() }
                return backupState
            }
            logger.error("Backup file also corrupted, state recovery failed")
        }

        return nil
    }

    /// Load state from a specific file path
    private func loadStateFromFile(_ path: String) throws -> WillpowerState? {
        let url = URL(fileURLWithPath: path)
        guard fileManager.fileExists(atPath: path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try decoder.decode(WillpowerState.self, from: data)
    }

    /// Restore state.json from backup file
    private func restoreFromBackup() throws {
        guard fileManager.fileExists(atPath: stateBackupFile) else { return }

        let data = try Data(contentsOf: URL(fileURLWithPath: stateBackupFile))
        try publish(data, to: stateFile, permissions: 0o640)
        logger.info("Restored state.json from backup")
    }

    /// Load state or return a default empty state
    /// Attempts recovery from backup before falling back to default
    public func loadStateOrDefault() -> WillpowerState {
        do {
            return try loadState() ?? WillpowerState()
        } catch {
            logger.error("Error loading state: \(error.localizedDescription). Returning default.")
            return WillpowerState()
        }
    }

    // MARK: - Commands (App -> Daemon)

    /// Queue a command for the daemon to process.
    public func queueCommand(_ command: DaemonCommand) throws {
        let wrapper = CommandWrapper(command: command)
        let data = try encoder.encode(wrapper)
        try ensureCommandsDirectory()
        // Keep sequential calls ordered even within one millisecond or after a clock adjustment.
        let milliseconds = commandClockLock.withLock {
            lastCommandMilliseconds = max(Int64(Date().timeIntervalSince1970 * 1_000),
                                          lastCommandMilliseconds + 1)
            return lastCommandMilliseconds
        }
        let filename = "\(milliseconds)-\(wrapper.id.uuidString).json"
        try publish(data, to: commandsDirectory + "/" + filename, permissions: 0o660)
    }

    /// Load each published command independently. The daemon is the sole consumer.
    public func loadPendingCommands() throws -> [(wrapper: CommandWrapper, handle: CommandHandle)] {
        let filenames = try fileManager.contentsOfDirectory(atPath: commandsDirectory)
            .filter { !$0.hasPrefix(".") }.sorted()
        var pending: [(wrapper: CommandWrapper, handle: CommandHandle)] = []
        for filename in filenames {
            let handle = CommandHandle(filename: filename)
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: commandsDirectory + "/" + filename))
                let wrapper = try decoder.decode(CommandWrapper.self, from: data)
                pending.append((wrapper, handle))
            } catch is DecodingError {
                logger.error("Removing undecodable command: \(filename)")
                try markCommandProcessed(handle)
            } catch {
                logger.error("Cannot read command \(filename): \(error.localizedDescription)")
            }
        }
        return pending
    }

    /// Remove only this command. Repeated acknowledgements are harmless.
    public func markCommandProcessed(_ handle: CommandHandle) throws {
        let path = commandsDirectory + "/" + handle.filename
        if unlink(path) != 0 && errno != ENOENT {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    // MARK: - Daemon Heartbeat

    /// Update daemon heartbeat (called periodically by daemon)
    public func updateDaemonHeartbeat() {
        let timestamp = Date().timeIntervalSince1970

        ensureIPCDirectory()
        let timestampString = String(timestamp)
        do {
            try publish(Data(timestampString.utf8), to: heartbeatFile, permissions: 0o640)
        } catch {
            logger.error("Cannot write heartbeat: \(error.localizedDescription)")
        }
    }

    /// Check if daemon is alive (heartbeat within threshold)
    public func isDaemonAlive(threshold: TimeInterval = 15.0) -> Bool {
        if fileManager.fileExists(atPath: heartbeatFile),
           let contents = try? String(contentsOfFile: heartbeatFile, encoding: .utf8),
           let timestamp = TimeInterval(contents) {
            return Date().timeIntervalSince1970 - timestamp < threshold
        }
        return false
    }

    /// Get last daemon heartbeat time
    public func lastDaemonHeartbeat() -> Date? {
        if fileManager.fileExists(atPath: heartbeatFile),
           let contents = try? String(contentsOfFile: heartbeatFile, encoding: .utf8),
           let timestamp = TimeInterval(contents) {
            return Date(timeIntervalSince1970: timestamp)
        }
        return nil
    }

    // MARK: - Convenience Methods

    /// Send an activate command for a blocklist
    public func activateBlocklist(
        _ blocklistId: UUID,
        trigger: TriggerConfig? = nil,
        isLocked: Bool = true
    ) throws {
        try queueCommand(.activateBlocklist(blocklistId: blocklistId, trigger: trigger, isLocked: isLocked))
    }

    /// Send a deactivate command for a blocklist
    public func deactivateBlocklist(_ blocklistId: UUID) throws {
        try queueCommand(.deactivateBlocklist(blocklistId: blocklistId))
    }

    /// Send updated blocklist configurations to daemon
    public func updateBlocklists(_ blocklists: [BlocklistConfig]) throws {
        try queueCommand(.updateBlocklists(blocklists))
    }

    /// Report a URL visit (called by app which runs BrowserMonitor)
    public func reportVisit(patternId: UUID, url: String) throws {
        try queueCommand(.reportVisit(patternId: patternId, url: url))
    }

    /// Send updated independent triggers to daemon
    public func updateIndependentTriggers(_ triggers: [IndependentTrigger]) throws {
        try queueCommand(.updateIndependentTriggers(triggers))
    }

    /// Delete a specific independent trigger
    public func deleteIndependentTrigger(triggerId: UUID) throws {
        try queueCommand(.deleteIndependentTrigger(triggerId: triggerId))
    }

    /// Update the global daily visit counter reset time
    public func updateDailyResetTime(hour: Int, minute: Int) throws {
        try queueCommand(.updateDailyResetTime(hour: hour, minute: minute))
    }
}
