import Foundation

extension DaemonCore {
    /// True while a locked block, or a limit the user committed to, depends on the app watching browser tabs.
    public static func needsApp(_ state: WillpowerState, now: Date) -> Bool {
        state.activeBlocks.contains { $0.isHeld(at: now) && !$0.keywords.isEmpty }
            || (state.commitmentDelay > 0 && state.independentTriggers.contains(where: \.isEnabled))
    }
}

/// Notices that the app was quit while it is needed. A short wait leaves room for updates and restarts.
public struct AppKeeper: Sendable {
    public static let patience: TimeInterval = 15
    private var missingSince: TimeInterval?

    public init() {}

    /// Returns true when the app should be opened now.
    public mutating func shouldOpen(isNeeded: Bool, isRunning: Bool, uptime: TimeInterval) -> Bool {
        guard isNeeded, !isRunning else {
            missingSince = nil
            return false
        }
        guard let since = missingSince else {
            missingSince = uptime
            return false
        }
        guard uptime - since >= Self.patience else { return false }
        missingSince = uptime
        return true
    }
}

#if os(macOS)
import Darwin
import SystemConfiguration

extension AppKeeper {
    /// The app this daemon ships in.
    public static var app: URL? {
        guard let folder = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent(),
              folder.path.hasSuffix(".app/Contents/MacOS") else { return nil }
        return folder.deletingLastPathComponent().deletingLastPathComponent()
    }

    public static func isRunning(_ app: URL) -> Bool {
        let executable = app.appending(path: "Contents/MacOS/Willpower").path
        var pids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return pids.prefix(max(0, Int(count))).contains { pid in
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            return length > 0 && String(decoding: buffer.prefix(Int(length)), as: UTF8.self) == executable
        }
    }

    /// Opens the app hidden, as the user at the screen.
    public static func open(_ app: URL) throws {
        var uid: uid_t = 0
        guard let user = SCDynamicStoreCopyConsoleUser(nil, &uid, nil) as String?, uid != 0, user != "loginwindow" else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["asuser", "\(uid)", "/usr/bin/sudo", "-u", "#\(uid)",
                             "/usr/bin/open", "-gj", app.path, "--args", "--background"]
        try process.runWithTimeout(10)
    }
}
#endif
