import Foundation
import os.log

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
            }
        }
    }

    public init() {}

    public func applyBlocklist(domains: [String]) throws {
        let contents = Self.removingWillpowerSection(from: try readHostsFile())

        guard !domains.isEmpty else {
            try writeHostsFile(contents)
            return
        }

        var newContents = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        if !newContents.isEmpty {
            newContents += "\n\n"
        }
        newContents += Self.markerStart + "\n"
        newContents += generateBlockEntries(for: domains)
        newContents += Self.markerEnd + "\n"

        try writeHostsFile(newContents)
    }

    public func flushDNSCache() throws {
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

    public func applyBlocklistAndFlush(domains: [String]) throws {
        try applyBlocklist(domains: domains)
        try flushDNSCache()
    }

    private func readHostsFile() throws -> String {
        let url = URL(fileURLWithPath: Self.hostsPath)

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
        let url = URL(fileURLWithPath: Self.hostsPath)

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

    private func generateBlockEntries(for domains: [String]) -> String {
        let uniqueDomains = Set(domains.compactMap { DomainParser.legacyDomain($0) })

        // Use ::1 and :: for IPv6 blocking (critical - browsers use IPv6!)
        var entries: [String] = []

        for domain in uniqueDomains.sorted() {
            entries.append("127.0.0.1 \(domain)")
            entries.append("127.0.0.1 www.\(domain)")
            entries.append("0.0.0.0 \(domain)")
            entries.append("0.0.0.0 www.\(domain)")
            entries.append("::1 \(domain)")
            entries.append("::1 www.\(domain)")
            entries.append(":: \(domain)")
            entries.append(":: www.\(domain)")
        }

        return entries.joined(separator: "\n") + "\n"
    }
}

