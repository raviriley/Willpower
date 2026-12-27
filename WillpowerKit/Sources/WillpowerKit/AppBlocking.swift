import Foundation

public struct RunningProcess: Sendable, Equatable {
    public var pid: Int32
    public var parent: Int32
    /// Bundle identifiers of every app bundle around the executable, and the identifier it was signed with.
    public var identifiers: Set<String>
    /// True for the parts of macOS and Willpower that must keep running.
    public var isProtected: Bool

    public init(pid: Int32, parent: Int32, identifiers: Set<String>, isProtected: Bool = false) {
        self.pid = pid
        self.parent = parent
        self.identifiers = identifiers
        self.isProtected = isProtected
    }
}

public enum AppBlocking {
    /// Apps macOS needs to stay usable, and Willpower itself.
    public static let protectedApps: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
        "com.apple.WindowManager", "com.apple.controlcenter", "com.apple.notificationcenterui",
        "com.apple.Spotlight", "com.apple.SecurityAgent", "raviriley.Willpower", "raviriley.WillpowerDaemon"
    ]

    /// True when an app's name starts with one of `names`, in whole words. "BBC" finds BBC News, and "Rumble" does not find
    /// Warcraft Rumble. A single letter has to be the whole name, so "X" finds neither Xcode nor X-Plane.
    public static func isApp(named name: String, oneOf names: [String]) -> Bool {
        let app = words(in: name)
        return names.contains { name in
            let wanted = words(in: name)
            guard !wanted.isEmpty else { return false }
            return wanted.joined().count == 1 ? app == wanted : app.starts(with: wanted)
        }
    }

    /// Keeps "+", which tells Disney+ from Disney's games, and drops "The", which news apps use or leave out.
    private static func words(in name: String) -> [String] {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "+" }.map(String.init)
        return words.count > 1 && words.first == "the" ? Array(words.dropFirst()) : words
    }

    /// The processes to end: blocked apps and everything they started, children first, so a launcher
    /// such as Steam cannot leave its game running.
    public static func processesToEnd(_ processes: [RunningProcess], blocked: Set<String>) -> [Int32] {
        let blocked = blocked.subtracting(protectedApps)
        guard !blocked.isEmpty else { return [] }
        let children = Dictionary(grouping: processes.filter { $0.pid != $0.parent }, by: \.parent)
        var ordered: [Int32] = []
        var seen = Set<Int32>()

        func visit(_ process: RunningProcess) {
            guard process.pid > 1, !process.isProtected, seen.insert(process.pid).inserted else { return }
            for child in children[process.pid] ?? [] { visit(child) }
            ordered.append(process.pid)
        }
        for process in processes where !process.identifiers.isDisjoint(with: blocked) { visit(process) }
        return ordered
    }
}

#if os(macOS)
import Darwin
import Security
import os

/// Lists processes and remembers which app each executable belongs to, so a pass over them stays cheap.
struct ProcessLister {
    private struct Executable: Hashable {
        var path: String
        var inode: UInt64
        var modified: Int
    }

    private struct Identity {
        var bundles: Set<String>
        /// Nil until the signature was read.
        var signed: Set<String>?
    }

    /// Reading a signature takes a millisecond or more, and hundreds of executables run at once. Reading a few
    /// per pass lets the first pass act on bundle identifiers right away.
    private static let signaturesPerPass = 40

    /// Willpower's own executables, whether the app or the daemon asks.
    private static let ownExecutables: Set<String> = {
        guard let folder = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() else { return [] }
        return Set(["Willpower", "WillpowerDaemon"].map { folder.appending(path: $0).path })
    }()

    private var known: [Executable: Identity] = [:]

    mutating func processes() -> [RunningProcess] {
        var pids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard count > 0 else { return [] }

        var current: [Executable: Identity] = [:]
        var signatures = 0
        var result: [RunningProcess] = []
        for pid in pids.prefix(Int(count)) where pid > 0 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
            var identifiers = Set<String>()
            var isProtected = false
            if let executable = Self.executable(of: pid) {
                // Nobody can edit a system app, so its bundle identifier is enough.
                var identity = current[executable] ?? known[executable]
                    ?? Identity(bundles: Self.bundleIdentifiers(around: executable.path), signed: executable.path.hasPrefix("/System/") ? [] : nil)
                if identity.signed == nil, signatures < Self.signaturesPerPass {
                    signatures += 1
                    identity.signed = Set([Self.signingIdentifier(of: pid)].compactMap(\.self))
                }
                current[executable] = identity
                identifiers = identity.bundles.union(identity.signed ?? [])
                // Any app can claim the identifier of the Finder. Only macOS can put one in this folder.
                isProtected = Self.ownExecutables.contains(executable.path)
                    || (executable.path.hasPrefix("/System/") && !identifiers.isDisjoint(with: AppBlocking.protectedApps))
            }
            result.append(RunningProcess(pid: pid, parent: Int32(info.pbi_ppid), identifiers: identifiers, isProtected: isProtected))
        }
        known = current
        return result
    }

    /// Nil for the system's own tools, which belong to no app.
    private static func executable(of pid: Int32) -> Executable? {
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let path = String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
        guard !["/usr/", "/sbin/", "/bin/"].contains(where: path.hasPrefix) else { return nil }
        guard !path.hasPrefix("/System/") || path.contains(".app/") else { return nil }
        var status = stat()
        _ = stat(path, &status)
        return Executable(path: path, inode: UInt64(status.st_ino), modified: status.st_mtimespec.tv_sec)
    }

    private static func bundleIdentifiers(around path: String) -> Set<String> {
        var identifiers = Set<String>()
        var url = URL(fileURLWithPath: path)
        while url.path != "/" {
            url.deleteLastPathComponent()
            guard url.pathExtension == "app" else { continue }
            // iPad apps on a Mac keep Info.plist at the top of the bundle.
            for plist in ["Contents/Info.plist", "Info.plist"] {
                if let identifier = NSDictionary(contentsOf: url.appending(path: plist))?["CFBundleIdentifier"] as? String {
                    identifiers.insert(identifier)
                    break
                }
            }
        }
        return identifiers
    }

    /// Survives an edited Info.plist, which `bundleIdentifiers(around:)` would otherwise believe.
    private static func signingIdentifier(of pid: Int32) -> String? {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, [], &information) == errSecSuccess else { return nil }
        return (information as? [String: Any])?[kSecCodeInfoIdentifier as String] as? String
    }
}

/// Ends blocked apps once a second. The daemon and the app both run one, so stopping either is not enough.
public final class AppBlockWorker: Sendable {
    private struct State {
        var blocked: Set<String> = []
        var isRunning = false
        /// Asked to quit in an earlier pass. Still here in the next one means force is needed.
        var asked: Set<Int32> = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// Only `queue` uses the lister. Its own lock keeps a slow first pass from stalling `setBlockedApps`.
    private let lister = OSAllocatedUnfairLock(initialState: ProcessLister())
    private let queue = DispatchQueue(label: "Willpower.apps", qos: .utility)
    private let interval: TimeInterval
    private let log = DaemonLogger()

    public init(interval: TimeInterval = 1) {
        self.interval = interval
    }

    public func setBlockedApps(_ identifiers: Set<String>) {
        let shouldStart = state.withLock {
            $0.blocked = identifiers
            guard !identifiers.isEmpty, !$0.isRunning else { return false }
            $0.isRunning = true
            return true
        }
        if shouldStart { queue.async { self.pass() } }
    }

    private func pass() {
        let blocked = state.withLock { state -> Set<String> in
            if state.blocked.isEmpty {
                state.isRunning = false
                state.asked = []
            }
            return state.blocked
        }
        guard !blocked.isEmpty else { return }

        let processes = lister.withLock { $0.processes() }
        let asked = state.withLock { $0.asked }
        let targets = AppBlocking.processesToEnd(processes, blocked: blocked).filter { $0 != getpid() }
        for pid in targets {
            kill(pid, asked.contains(pid) ? SIGKILL : SIGTERM)
            if !asked.contains(pid) { log.info("Closing blocked app (pid \(pid))") }
        }
        state.withLock { $0.asked = Set(targets) }
        queue.asyncAfter(deadline: .now() + interval) { self.pass() }
    }
}
#endif
