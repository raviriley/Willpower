#if os(macOS)
import Foundation
import os

private let logger = WillpowerLogger.hosts

public final class HostsManager: Sendable {

    public static let hostsPath = "/etc/hosts"
    public static let markerStart = "## WILLPOWER-START"
    public static let markerEnd = "## WILLPOWER-END"

    public enum HostsError: Error, LocalizedError {
        case fileNotFound
        case readError(underlying: Error)
        case writeError(underlying: Error)
        case invalidHostsFormat
        case permissionDenied
        case noAdultDomains

        public var errorDescription: String? {
            switch self {
            case .fileNotFound:
                return "Hosts file not found at /etc/hosts"
            case .readError(let e):
                return "Failed to read hosts file: \(e.localizedDescription)"
            case .writeError(let e):
                return "Failed to write hosts file: \(e.localizedDescription)"
            case .invalidHostsFormat:
                return "Hosts file has invalid format"
            case .permissionDenied:
                return "Permission denied - daemon must run as root"
            case .noAdultDomains:
                return "The list of adult websites is missing or empty"
            }
        }
    }

    /// Used when a block starts and the file is missing.
    static let defaultContents = "127.0.0.1\tlocalhost\n255.255.255.255\tbroadcasthost\n::1\tlocalhost\n"

    /// The names an adult filter adds, one per line. Lines that start with # are comments.
    private let adultDomains: @Sendable () -> [String]
    private let path: String
    private let flush: @Sendable () throws -> Void
    private let state = OSAllocatedUnfairLock(initialState: Applied())
    private let unfinished = OSAllocatedUnfairLock(initialState: Unfinished())

    private struct Applied {
        var names: Set<String> = []
        var blocksAdultContent = false
        var section = ""
        var fileVersion: FileVersion?
    }

    private struct Unfinished {
        var needsFlush = false
        var hasFailed = false
    }

    private struct FileVersion: Equatable {
        var inode: UInt64
        var size: Int64
        var modified: Double
    }

    public init(path: String = HostsManager.hostsPath, adultDomains: @escaping @Sendable () -> [String] = { [] },
                flush: @escaping @Sendable () throws -> Void = HostsManager.flushDNSCache) {
        self.path = path
        self.adultDomains = adultDomains
        self.flush = flush
    }

    /// Updates the file and clears the DNS cache after a change. A step that fails runs again on the next call.
    /// Returns true when `names` are blocked now but were not after the last call. A browser may have connected in between.
    public func update(names: Set<String>, blocksAdultContent: Bool = false, onError: (Error) -> Void) -> Bool {
        var isBlocked = true
        do {
            try apply(names: names, blocksAdultContent: blocksAdultContent)
        } catch HostsError.noAdultDomains {
            // `apply` wrote `names` before it threw this.
            onError(HostsError.noAdultDomains)
        } catch {
            isBlocked = false
            onError(error)
        }
        if unfinished.withLock({ $0.needsFlush }) {
            do {
                try flush()
                unfinished.withLock { $0.needsFlush = false }
            } catch {
                isBlocked = false
                onError(error)
            }
        }
        return unfinished.withLock { [isBlocked] unfinished in
            defer { unfinished.hasFailed = !isBlocked }
            return isBlocked && unfinished.hasFailed
        }
    }

    /// Makes the file's Willpower section match `names`, whoever changed it. Returns true when it wrote the file.
    /// An unchanged file costs one `stat`.
    @discardableResult
    func apply(names: Set<String>, blocksAdultContent: Bool = false) throws -> Bool {
        let previous = state.withLock { $0 }
        let isSameSection = previous.names == names && previous.blocksAdultContent == blocksAdultContent
        if isSameSection, let version = previous.fileVersion, version == fileVersion() { return false }

        var section = previous.section
        var isIncomplete = false
        if !isSameSection || previous.fileVersion == nil {
            let adult = blocksAdultContent ? adultDomains() : []
            isIncomplete = blocksAdultContent && adult.isEmpty
            section = Self.section(names: names, adultDomains: adult)
        }
        let current: String?
        do {
            current = try readHostsFile()
        } catch HostsError.fileNotFound {
            guard !section.isEmpty else { return false }
            current = nil
        }
        let expected = Self.contents(current ?? Self.defaultContents, with: section)
        let needsWrite = current != expected
        if needsWrite {
            try writeHostsFile(expected)
            unfinished.withLock { $0.needsFlush = true }
        }
        let version = fileVersion()
        let applied = Applied(names: names, blocksAdultContent: blocksAdultContent, section: section, fileVersion: version)
        state.withLock { $0 = applied }
        if isIncomplete {
            // Block the other names, and look for the list again next time.
            state.withLock { $0.fileVersion = nil }
            throw HostsError.noAdultDomains
        }
        return needsWrite
    }

    private func fileVersion() -> FileVersion? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000
        return FileVersion(inode: info.st_ino, size: info.st_size, modified: modified)
    }

    static func contents(_ contents: String, with section: String) -> String {
        let rest = removingWillpowerSection(from: contents)
        guard !section.isEmpty else { return rest }
        let trimmed = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty ? "" : trimmed + "\n\n") + section
    }

    public static func flushDNSCache() throws {
        let flush = Process()
        flush.executableURL = URL(fileURLWithPath: "/usr/bin/dscacheutil")
        flush.arguments = ["-flushcache"]
        try flush.runWithTimeout(2)

        let reload = Process()
        reload.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        reload.arguments = ["-HUP", "mDNSResponder"]
        try reload.runWithTimeout(2)

        logger.info("DNS cache flushed")
    }

    private func readHostsFile() throws -> String {
        let url = URL(fileURLWithPath: path)

        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
                throw HostsError.fileNotFound
            } else if error.domain == NSPOSIXErrorDomain && error.code == Int(EACCES) {
                throw HostsError.permissionDenied
            } else {
                throw HostsError.readError(underlying: error)
            }
        }
    }

    private func writeHostsFile(_ contents: String) throws {
        let url = URL(fileURLWithPath: path)

        do {
            try contents.write(to: url, atomically: true, encoding: .utf8)
        } catch let error as NSError {
            if error.domain == NSPOSIXErrorDomain && error.code == Int(EACCES) {
                throw HostsError.permissionDenied
            } else {
                throw HostsError.writeError(underlying: error)
            }
        }
    }

    /// Removes each marked section and the blank lines before it. A START marker
    /// with no END after it loses only its own line, so hand edits never remove user lines.
    static func removingWillpowerSection(from contents: String) -> String {
        var lines = contents.components(separatedBy: "\n")
        let isMarker = { (line: String, marker: String) in line.trimmingCharacters(in: .whitespacesAndNewlines) == marker }
        var searchFrom = 0
        while let start = lines[searchFrom...].firstIndex(where: { isMarker($0, markerStart) }) {
            guard let end = lines[(start + 1)...].firstIndex(where: { isMarker($0, markerEnd) }) else {
                lines.remove(at: start)
                searchFrom = start
                continue
            }
            var first = start
            while first > 0 && lines[first - 1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                first -= 1
            }
            lines.removeSubrange(first...end)
            searchFrom = first
        }
        return lines.joined(separator: "\n")
    }

    static func section(names: Set<String>, adultDomains: [String]) -> String {
        let hosts = Set(names.compactMap { DomainParser.hostName($0, normalize: false) })
        let adultHosts = adultDomains.compactMap { DomainParser.hostName($0, normalize: false) }
        guard !hosts.isEmpty || !adultHosts.isEmpty else { return "" }
        var entries = [markerStart]
        // ::1 and :: matter because browsers prefer IPv6.
        for host in hosts.sorted() {
            // macOS looks some names up through the relay. At a loopback address it waits up to 10 seconds before it gives up.
            let addresses = SiteCatalog.privateRelayHosts.contains(host) ? ["0.0.0.0", "::"] : ["127.0.0.1", "0.0.0.0", "::1", "::"]
            entries += addresses.map { "\($0) \(host)" }
        }
        // One line per address family keeps a list this long readable for the resolver.
        for host in adultHosts where !hosts.contains(host) && !SiteCatalog.neverBlocked.contains(host) {
            entries.append("0.0.0.0 \(host)")
            entries.append(":: \(host)")
        }
        entries.append(markerEnd)
        return entries.joined(separator: "\n") + "\n"
    }
}
#endif
