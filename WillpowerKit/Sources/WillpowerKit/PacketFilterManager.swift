#if os(macOS)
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

    /// The addresses Google's own sites answer from, taken from https://www.gstatic.com/ipranges/goog.json
    /// without the ranges that Google Cloud customers use.
    static let googleAddresses = [
        "64.233.160.0/19", "66.102.0.0/20", "72.14.192.0/18", "74.125.0.0/16", "108.177.0.0/17",
        "142.250.0.0/15", "172.217.0.0/16", "172.253.0.0/16", "173.194.0.0/16", "192.178.0.0/15",
        "209.85.128.0/17", "216.58.192.0/19", "216.239.32.0/19",
        "2001:4860::/32", "2404:6800::/32", "2404:f340::/32", "2607:f8b0::/32", "2800:3f0::/32",
        "2a00:1450::/32", "2c0f:fb50::/32"
    ]

    /// The ranges iCloud Private Relay answers from, found in December 2026 by looking its names up for networks around the
    /// world. The first line is Apple's, and iCloud Drive and sign-in answer from it too. The second is Akamai's.
    static let privateRelayAddresses = [
        "17.248.0.0/16", "17.250.0.0/16", "2403:300::/32", "2620:149::/32", "2a01:b740::/32",
        "172.224.0.0/16", "2a02:26f7::/32"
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

    struct Resolution: Sendable {
        var addresses: [String]
        var failed: Bool
    }

    private let resolve: @Sendable (String) -> Resolution
    private let load: @Sendable (String) throws -> Void
    private let loadedRules = OSAllocatedUnfairLock<String?>(initialState: nil)

    public convenience init() {
        self.init(resolve: Self.resolveHostname, load: { rules in
            guard getuid() == 0 else { throw PFError.permissionDenied }
            try Self.writeAnchorFile(rules: rules)
            try Self.ensureAnchorInPfConf()
            try Self.enablePF()
        })
    }

    init(resolve: @escaping @Sendable (String) -> Resolution, load: @escaping @Sendable (String) throws -> Void) {
        self.resolve = resolve
        self.load = load
    }

    public func stopBlock() throws {
        guard getuid() == 0 else {
            throw PFError.permissionDenied
        }

        loadedRules.withLock { $0 = nil }
        try Self.writeAnchorFile(rules: "")

        try Self.reloadAnchor()

        logger.info("Stopped pf blocking")
    }

    /// Makes the next `applyRules` load its rules even if they did not change.
    public func forgetLoadedRules() {
        loadedRules.withLock { $0 = nil }
    }

    /// Applies the rules it could resolve, then throws if any lookup failed so the caller retries.
    /// A retry that produces the same rules does not reload PF, which would flush its connection states.
    public func applyRules(blockedDomains: [String], allowedDomains: [String], isAllowListActive: Bool, blocksAdultContent: Bool = false) throws {
        if blockedDomains.isEmpty && !isAllowListActive && !blocksAdultContent {
            try stopBlock()
            return
        }

        // Blocking an address YouTube answers from also blocks Docs, Meet, and Google sign-in,
        // and YouTube still answers from the others. The hosts file blocks these sites by name.
        let addressableDomains = blockedDomains.flatMap(SiteCatalog.sites(blocking:)).filter {
            !SiteCatalog.isServedByGoogle($0) && !SiteCatalog.neverBlocked.contains($0)
        }
        var blockedHostnames = Set(addressableDomains)
        for domain in addressableDomains where !domain.hasPrefix("www.") {
            blockedHostnames.insert("www.\(domain)")
        }
        blockedHostnames.formUnion(SiteCatalog.privateRelayHosts)

        var allowedHostnames = Set<String>()
        if isAllowListActive {
            allowedHostnames.formUnion(allowedDomains)
            allowedHostnames.formUnion(Self.essentialSystemDomains)
            for domain in allowedDomains + Self.essentialSystemDomains where !domain.hasPrefix("www.") {
                allowedHostnames.insert("www.\(domain)")
            }
        }

        let hostnames = Array(blockedHostnames.union(allowedHostnames))
        let resolved = OSAllocatedUnfairLock(initialState: [String: Resolution]())
        DispatchQueue.concurrentPerform(iterations: hostnames.count) { index in
            let hostname = hostnames[index]
            let resolution = resolve(hostname)
            resolved.withLock { $0[hostname] = resolution }
        }
        let results = resolved.withLock { $0 }
        let blockedIPs = Set(blockedHostnames.flatMap { results[$0]?.addresses ?? [] })
        var allowedIPs = Set(allowedHostnames.flatMap { results[$0]?.addresses ?? [] })
        allowedIPs.subtract(blockedIPs)

        let rules = generateUnifiedRules(
            blockedIPs: blockedIPs.sorted(),
            allowedIPs: allowedIPs.sorted(),
            isAllowListActive: isAllowListActive,
            cutsGoogleConnections: blockedDomains.contains(where: SiteCatalog.isServedByGoogle)
        )

        if loadedRules.withLock({ $0 }) != rules {
            loadedRules.withLock { $0 = nil }
            try load(rules)
            loadedRules.withLock { $0 = rules }
            logger.info("Applied unified rules: \(blockedIPs.count) blocked IPs, \(allowedIPs.count) allowed IPs, allowList=\(isAllowListActive)")
        }

        let unresolved = hostnames.filter { results[$0]?.failed ?? true }.sorted()
        if !unresolved.isEmpty {
            throw PFError.resolutionFailed(unresolved.joined(separator: ", "))
        }
    }

    private static func resolveHostname(_ hostname: String) -> Resolution {
        guard DomainParser.hostName(hostname, normalize: false) != nil else {
            logger.warning("Skipping domain that is not a plain host name")
            return Resolution(addresses: [], failed: false)
        }
        var ips: [String] = []
        var failed = false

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
            failed = true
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
            failed = true
            logger.debug("dig AAAA failed for \(hostname): \(error.localizedDescription)")
        }

        if ips.isEmpty {
            logger.debug("No IPs resolved for \(hostname)")
        } else {
            logger.debug("Resolved \(hostname) -> \(ips)")
        }

        return Resolution(addresses: ips, failed: failed)
    }

    private func generateUnifiedRules(blockedIPs: [String], allowedIPs: [String], isAllowListActive: Bool, cutsGoogleConnections: Bool) -> String {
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

        // One lookup returns only some of the relay's addresses, so Safari can hold a connection to one the rules above miss.
        rules.append("")
        rules.append("# Private Relay is blocked by name")
        rules += cutConnections(to: Self.privateRelayAddresses, isAllowListActive: isAllowListActive)
        if cutsGoogleConnections {
            rules.append("")
            rules.append("# Google sites are blocked by name")
            rules += cutConnections(to: Self.googleAddresses, isAllowListActive: isAllowListActive)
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

    /// Refuses packets of connections opened before the block, and QUIC, so a browser has to connect again and look the name up.
    private func cutConnections(to addresses: [String], isAllowListActive: Bool) -> [String] {
        let list = "{ \(addresses.joined(separator: ", ")) }"
        let quic = "block return out quick proto udp from any to \(list) port 443"
        // The allowlist rules already refuse older connections.
        guard !isAllowListActive else { return [quic] }
        return [quic, "pass out quick proto tcp from any to \(list) flags S/SA keep state", "block return out quick proto tcp from any to \(list)"]
    }

    private static func writeAnchorFile(rules: String) throws {
        let url = URL(fileURLWithPath: Self.anchorPath)

        do {
            try rules.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: Self.anchorPath)
        } catch {
            throw PFError.configurationError("Failed to write anchor file: \(error.localizedDescription)")
        }
    }

    private static func ensureAnchorInPfConf() throws {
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

    private static func enablePF() throws {
        // Use -E (reference-counted enable) with -f (load config) and -F states (flush)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/sbin/pfctl")
        process.arguments = ["-E", "-f", Self.pfConfPath, "-F", "states"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        try process.runWithTimeout()

        logger.info("pf enabled and rules loaded (pfctl -E -f -F states)")
    }

    /// False when something else turned PF off or removed the rules, such as `pfctl -d` or a VPN app.
    public func isIntact() -> Bool {
        guard let rules = loadedRules.withLock({ $0 }), !rules.isEmpty else { return true }
        func output(_ arguments: [String]) -> String? {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/sbin/pfctl")
            process.arguments = arguments
            process.standardOutput = Pipe()
            process.standardError = FileHandle.nullDevice
            return (try? process.runWithTimeout()).map { String(decoding: $0, as: UTF8.self) }
        }
        // A command that fails says nothing about the rules.
        guard let info = output(["-s", "info"]), let main = output(["-s", "rules"]),
              let anchor = output(["-a", Self.anchorName, "-s", "rules"]) else { return true }
        let intact = info.contains("Status: Enabled") && main.contains("anchor \"\(Self.anchorName)\"") && !anchor.isEmpty
        if !intact {
            logger.warning("Firewall rules were removed during a block; loading them again")
            loadedRules.withLock { $0 = nil }
        }
        return intact
    }

    private static func reloadAnchor() throws {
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
#endif
