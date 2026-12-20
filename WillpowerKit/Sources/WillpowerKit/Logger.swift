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
        case daemonManager = "DaemonManager"
        case appDelegate = "AppDelegate"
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

/// Logs daemon messages publicly; launchd discards the daemon's stdout.
public struct DaemonLogger: Sendable {
    private let osLogger: Logger

    public init(category: WillpowerLogger.Category = .daemon) {
        self.osLogger = WillpowerLogger.logger(
            subsystem: WillpowerLogger.daemonSubsystem,
            category: category
        )
    }

    public func info(_ message: String) {
        osLogger.info("\(message, privacy: .public)")
    }

    public func debug(_ message: String) {
        osLogger.debug("\(message, privacy: .public)")
    }

    public func warning(_ message: String) {
        osLogger.warning("\(message, privacy: .public)")
    }

    public func error(_ message: String) {
        osLogger.error("\(message, privacy: .public)")
    }

    public func fault(_ message: String) {
        osLogger.fault("\(message, privacy: .public)")
    }
}
