import Foundation
import os.log

private let logger = WillpowerLogger.hosts

public final class HostsManager: Sendable {

    public static let hostsPath = "/etc/hosts"
    public static let markerStart = "## WILLPOWER-START"
    public static let markerEnd = "## WILLPOWER-END"

    private static let lockPath = "/tmp/willpower_hosts.lock"

    public enum HostsError: Error, LocalizedError {
        case fileNotFound
        case readError(underlying: Error)
        case writeError(underlying: Error)
        case lockAcquisitionFailed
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
            case .lockAcquisitionFailed:
                return "Could not acquire lock for hosts file modification"
            case .invalidHostsFormat:
                return "Hosts file has invalid format"
            case .permissionDenied:
                return "Permission denied - daemon must run as root"
            }
        }
    }

    public init() {}

    public func applyBlocklist(domains: [String]) throws {
        try withFileLock {
            var contents = try readHostsFile()

            contents = removeWillpowerBlock(from: contents)

            guard !domains.isEmpty else {
                try writeHostsFile(contents)
                return
            }

            let blockEntries = generateBlockEntries(for: domains)

            var newContents = contents.trimmingCharacters(in: .whitespacesAndNewlines)
            if !newContents.isEmpty {
                newContents += "\n\n"
            }
            newContents += Self.markerStart + "\n"
            newContents += blockEntries
            newContents += Self.markerEnd + "\n"

            try writeHostsFile(newContents)
        }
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

    private func removeWillpowerBlock(from contents: String) -> String {
        guard let startRange = contents.range(of: Self.markerStart),
              let endRange = contents.range(of: Self.markerEnd) else {
            return contents
        }

        var removeEnd = endRange.upperBound
        if removeEnd < contents.endIndex && contents[removeEnd] == "\n" {
            removeEnd = contents.index(after: removeEnd)
        }

        var removeStart = startRange.lowerBound
        while removeStart > contents.startIndex {
            let prev = contents.index(before: removeStart)
            if contents[prev] == "\n" {
                removeStart = prev
            } else {
                break
            }
        }

        var result = contents
        result.removeSubrange(removeStart..<removeEnd)
        return result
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

    private func withFileLock<T>(_ operation: () throws -> T) throws -> T {
        let lockFD = open(Self.lockPath, O_CREAT | O_RDWR, 0o644)
        guard lockFD >= 0 else {
            throw HostsError.lockAcquisitionFailed
        }
        defer { close(lockFD) }

        guard flock(lockFD, LOCK_EX) == 0 else {
            throw HostsError.lockAcquisitionFailed
        }
        defer { flock(lockFD, LOCK_UN) }

        return try operation()
    }
}

