import Foundation
import os.log

public enum WillpowerLogger {

    public static let appSubsystem = "com.raviriley.Willpower"

    public static let daemonSubsystem = "com.raviriley.WillpowerDaemon"

    public static let kitSubsystem = "com.raviriley.WillpowerKit"

    public enum Category: String {
        case ipc = "IPC"
        case hosts = "Hosts"
        case packetFilter = "PacketFilter"
        case browser = "BrowserMonitor"
        case viewModel = "ViewModel"
        case daemon = "Daemon"
        case settings = "Settings"
    }

    public static func logger(subsystem: String, category: Category) -> Logger {
        Logger(subsystem: subsystem, category: category.rawValue)
    }

    public static var ipc: Logger {
        logger(subsystem: kitSubsystem, category: .ipc)
    }

    public static var hosts: Logger {
        logger(subsystem: kitSubsystem, category: .hosts)
    }

    public static var packetFilter: Logger {
        logger(subsystem: kitSubsystem, category: .packetFilter)
    }

    public static var browser: Logger {
        logger(subsystem: kitSubsystem, category: .browser)
    }

    public static var viewModel: Logger {
        logger(subsystem: appSubsystem, category: .viewModel)
    }

    public static var settings: Logger {
        logger(subsystem: appSubsystem, category: .settings)
    }
}

/// Special logger for daemon that flushes stdout (needed for launchd logging)
public struct DaemonLogger: Sendable {
    private let osLogger: Logger
    private let prefix: String

    public init(category: WillpowerLogger.Category = .daemon) {
        self.osLogger = WillpowerLogger.logger(
            subsystem: WillpowerLogger.daemonSubsystem,
            category: category
        )
        self.prefix = "[WillpowerDaemon]"
    }

    public func info(_ message: String) {
        osLogger.info("\(message, privacy: .public)")
        print("\(prefix) \(message)")
        fflush(stdout)
    }

    public func debug(_ message: String) {
        osLogger.debug("\(message, privacy: .public)")
    }

    public func warning(_ message: String) {
        osLogger.warning("\(message, privacy: .public)")
        print("\(prefix) WARNING: \(message)")
        fflush(stdout)
    }

    public func error(_ message: String) {
        osLogger.error("\(message, privacy: .public)")
        print("\(prefix) ERROR: \(message)")
        fflush(stdout)
    }

    public func fault(_ message: String) {
        osLogger.fault("\(message, privacy: .public)")
        print("\(prefix) FATAL: \(message)")
        fflush(stdout)
    }
}
