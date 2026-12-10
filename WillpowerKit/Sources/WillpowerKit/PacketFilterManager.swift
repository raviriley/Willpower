import Foundation
import os

private let logger = WillpowerLogger.packetFilter

/// This provides more reliable blocking than hosts file alone, as it blocks TCP/UDP connections
/// even when browsers have cached DNS entries.
public final class PacketFilterManager: Sendable {

    public static let anchorName = "com.willpower"

    public static let anchorPath = "/etc/pf.anchors/\(anchorName)"

    public static let pfConfPath = "/etc/pf.conf"

    public static let pfConfBackupPath = "/etc/pf.conf.willpower.backup"

    public static let essentialSystemDomains = [
        "apple.com", "icloud.com", "icloud-content.com", "cdn-apple.com",
        "mzstatic.com", "push.apple.com", "gs.apple.com", "swscan.apple.com",
        "swdist.apple.com", "mesu.apple.com", "appldnld.apple.com",
        "configuration.apple.com", "ocsp.apple.com", "ocsp2.apple.com",
        "crl.apple.com", "valid.apple.com", "captive.apple.com",
        "time.apple.com", "lcdn-locator.apple.com", "lcdn-registration.apple.com",
        "xp.apple.com", "aaplimg.com"
    ]

    public enum PFError: Error, LocalizedError {
        case permissionDenied
        case pfctlFailed(String)
        case resolutionFailed(String)
        case configurationError(String)

        public var errorDescription: String? {
            switch self {
            case .permissionDenied:
                return "Permission denied - must run as root"
            case .pfctlFailed(let msg):
                return "pfctl command failed: \(msg)"
            case .resolutionFailed(let msg):
                return "DNS resolution failed: \(msg)"
            case .configurationError(let msg):
                return "Configuration error: \(msg)"
            }
        }
    }

    public init() {}

    /// iCloud Private Relay domains - blocking these disables Private Relay
    /// This is necessary because Private Relay bypasses local network controls
    private static let privateRelayDomains = [
        "mask.icloud.com",
        "mask-h2.icloud.com",
        "mask-api.icloud.com",
        "mask.apple-dns.net"
    ]

    public func stopBlock() throws {
        guard getuid() == 0 else {
            throw PFError.permissionDenied
        }

        try writeAnchorFile(rules: "")

        try reloadAnchor()

        logger.info("Stopped pf blocking")
    }

    public func applyRules(blockedDomains: [String], allowedDomains: [String], isAllowListActive: Bool) throws {
        guard getuid() == 0 else {
            throw PFError.permissionDenied
        }

        if blockedDomains.isEmpty && !isAllowListActive {
            try stopBlock()
            return
        }

        var blockedHostnames = Set(blockedDomains)
        for domain in blockedDomains where !domain.hasPrefix("www.") {
            blockedHostnames.insert("www.\(domain)")
        }
        blockedHostnames.formUnion(Self.privateRelayDomains)

        var allowedHostnames = Set<String>()
        if isAllowListActive {
            allowedHostnames.formUnion(allowedDomains)
            allowedHostnames.formUnion(Self.essentialSystemDomains)
            for domain in allowedDomains + Self.essentialSystemDomains where !domain.hasPrefix("www.") {
                allowedHostnames.insert("www.\(domain)")
            }
        }

        let hostnames = Array(blockedHostnames.union(allowedHostnames))
        let resolved = OSAllocatedUnfairLock(initialState: [String: [String]]())
        DispatchQueue.concurrentPerform(iterations: hostnames.count) { index in
            let hostname = hostnames[index]
            let ips = resolveHostname(hostname)
            resolved.withLock { $0[hostname] = ips }
        }
        let addresses = resolved.withLock { $0 }
        let blockedIPs = Set(blockedHostnames.flatMap { addresses[$0] ?? [] })
        var allowedIPs = Set(allowedHostnames.flatMap { addresses[$0] ?? [] })
        allowedIPs.subtract(blockedIPs)

        let rules = generateUnifiedRules(
            blockedIPs: Array(blockedIPs),
            allowedIPs: Array(allowedIPs),
            isAllowListActive: isAllowListActive
        )

        try writeAnchorFile(rules: rules)

        try ensureAnchorInPfConf()

        try enablePF()

        logger.info("Applied unified rules: \(blockedIPs.count) blocked IPs, \(allowedIPs.count) allowed IPs, allowList=\(isAllowListActive)")
    }

    private func resolveHostname(_ hostname: String) -> [String] {
        var ips: [String] = []

        // Use dig to query external DNS directly, bypassing hosts file
        // This is critical because the hosts file may already have the domain blocked
        let process = Process()
        let pipe = Pipe()

        process.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
        process.arguments = ["+short", "+time=1", "+tries=1", "@8.8.8.8", hostname, "A"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            let data = try process.runWithTimeout()
            if let output = String(data: data, encoding: .utf8) {
                for line in output.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty && trimmed.range(of: "^[0-9.]+$", options: .regularExpression) != nil {
                        ips.append(trimmed)
                    }
                }
            }
        } catch {
            logger.debug("dig failed for \(hostname): \(error.localizedDescription)")
        }

        let process6 = Process()
        let pipe6 = Pipe()

        process6.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
        process6.arguments = ["+short", "+time=1", "+tries=1", "@8.8.8.8", hostname, "AAAA"]
        process6.standardOutput = pipe6
        process6.standardError = FileHandle.nullDevice

        do {
            let data = try process6.runWithTimeout()
            if let output = String(data: data, encoding: .utf8) {
                for line in output.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty && trimmed.contains(":") {
                        ips.append(trimmed)
                    }
                }
            }
        } catch {
            logger.debug("dig AAAA failed for \(hostname): \(error.localizedDescription)")
        }

        if ips.isEmpty {
            logger.debug("No IPs resolved for \(hostname)")
        } else {
            logger.debug("Resolved \(hostname) -> \(ips)")
        }

        return ips
    }

    private func generateUnifiedRules(blockedIPs: [String], allowedIPs: [String], isAllowListActive: Bool) -> String {
        var rules: [String] = []

        rules.append("# Infrastructure - always allowed")
        rules.append("pass out quick on lo0 all")
        rules.append("pass out quick proto udp from any to any port 53")
        rules.append("pass out quick proto tcp from any to any port 53")
        rules.append("pass out quick proto udp from any to any port { 67, 68 }")
        rules.append("pass out quick proto { tcp, udp } from any to 10.0.0.0/8")
        rules.append("pass out quick proto { tcp, udp } from any to 172.16.0.0/12")
        rules.append("pass out quick proto { tcp, udp } from any to 192.168.0.0/16")

        if !blockedIPs.isEmpty {
            rules.append("")
            rules.append("# Blocked domains")
            for ip in blockedIPs {
                rules.append("block return out quick proto tcp from any to \(ip)")
                rules.append("block return out quick proto udp from any to \(ip)")
            }
        }

        if isAllowListActive {
            if !allowedIPs.isEmpty {
                rules.append("")
                rules.append("# Allowed domains (allow list)")
                for ip in allowedIPs {
                    rules.append("pass out quick proto { tcp, udp } from any to \(ip)")
                }
            }

            rules.append("")
            rules.append("# Block all other web traffic (allow list enforcement)")
            rules.append("block return out quick proto tcp from any to any port { 80, 443 }")
            rules.append("block return out quick proto udp from any to any port { 80, 443 }")
        }

        return rules.joined(separator: "\n") + "\n"
    }

    private func writeAnchorFile(rules: String) throws {
        let url = URL(fileURLWithPath: Self.anchorPath)

        do {
            try rules.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: Self.anchorPath)
        } catch {
            throw PFError.configurationError("Failed to write anchor file: \(error.localizedDescription)")
        }
    }

    private func ensureAnchorInPfConf() throws {
        let anchorLine = "anchor \"\(Self.anchorName)\""
        let loadLine = "load anchor \"\(Self.anchorName)\" from \"\(Self.anchorPath)\""

        let url = URL(fileURLWithPath: Self.pfConfPath)
        var contents: String

        do {
            contents = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw PFError.configurationError("Failed to read pf.conf: \(error.localizedDescription)")
        }

        if contents.contains(anchorLine) {
            return
        }

        let backupURL = URL(fileURLWithPath: Self.pfConfBackupPath)
        if !FileManager.default.fileExists(atPath: Self.pfConfBackupPath) {
            try? contents.write(to: backupURL, atomically: true, encoding: .utf8)
        }

        var newContents = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        newContents += "\n\n# Willpower blocking rules\n"
        newContents += "\(anchorLine)\n"
        newContents += "\(loadLine)\n"

        do {
            try newContents.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw PFError.configurationError("Failed to update pf.conf: \(error.localizedDescription)")
        }
    }

    private func enablePF() throws {
        // Use -E (reference-counted enable) with -f (load config) and -F states (flush)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/sbin/pfctl")
        process.arguments = ["-E", "-f", Self.pfConfPath, "-F", "states"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        try process.runWithTimeout()

        logger.info("pf enabled and rules loaded (pfctl -E -f -F states)")
    }

    private func reloadAnchor() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/sbin/pfctl")
        process.arguments = ["-a", Self.anchorName, "-f", Self.anchorPath]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        try process.runWithTimeout()

        // Also flush states to break existing connections
        let flushProcess = Process()
        flushProcess.executableURL = URL(fileURLWithPath: "/sbin/pfctl")
        flushProcess.arguments = ["-F", "states"]
        flushProcess.standardOutput = FileHandle.nullDevice
        flushProcess.standardError = FileHandle.nullDevice

        try flushProcess.runWithTimeout()
    }
}
