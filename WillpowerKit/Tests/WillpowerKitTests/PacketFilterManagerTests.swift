import Foundation
import os
import Testing
@testable import WillpowerKit

struct PacketFilterManagerTests {
    private final class FakeNetwork: Sendable {
        let failing = OSAllocatedUnfairLock<Set<String>>(initialState: [])
        let loads = OSAllocatedUnfairLock<[String]>(initialState: [])
        let loadFails = OSAllocatedUnfairLock(initialState: false)
        let addresses = ["a.com": "192.0.2.1", "www.a.com": "192.0.2.2", "b.com": "192.0.2.3", "www.b.com": "192.0.2.4"]

        func manager() -> PacketFilterManager {
            PacketFilterManager(resolve: { host in
                if self.failing.withLock({ $0.contains(host) }) {
                    return .init(addresses: [], failed: true)
                }
                return .init(addresses: self.addresses[host].map { [$0] } ?? [], failed: false)
            }, load: { rules in
                self.loads.withLock { $0.append(rules) }
                if self.loadFails.withLock({ $0 }) { throw PacketFilterManager.PFError.pfctlFailed("test") }
            })
        }
    }

    @Test func failedLookupAppliesTheRestAndRetriesWithoutReloadingSameRules() throws {
        let network = FakeNetwork()
        let manager = network.manager()
        network.failing.withLock { $0 = ["b.com"] }

        #expect(throws: PacketFilterManager.PFError.self) {
            try manager.applyRules(blockedDomains: ["a.com", "b.com"], allowedDomains: [], isAllowListActive: false)
        }
        let first = try #require(network.loads.withLock { $0 }.last)
        #expect(first.contains("192.0.2.1") && first.contains("192.0.2.4") && !first.contains("192.0.2.3"))

        #expect(throws: PacketFilterManager.PFError.self) {
            try manager.applyRules(blockedDomains: ["a.com", "b.com"], allowedDomains: [], isAllowListActive: false)
        }
        #expect(network.loads.withLock { $0.count } == 1)

        network.failing.withLock { $0 = [] }
        try manager.applyRules(blockedDomains: ["a.com", "b.com"], allowedDomains: [], isAllowListActive: false)
        #expect(network.loads.withLock { $0.count } == 2)
        #expect(network.loads.withLock { $0 }.last?.contains("192.0.2.3") == true)
    }

    @Test func forgottenRulesAreLoadedAgain() throws {
        let network = FakeNetwork()
        let manager = network.manager()
        for expected in [1, 1, 2] {
            if expected == 2 { manager.forgetLoadedRules() }
            try manager.applyRules(blockedDomains: ["a.com"], allowedDomains: [], isAllowListActive: false)
            #expect(network.loads.withLock { $0.count } == expected)
        }
    }

    @Test func rulesLoadedBeforeAFailedLoadAreLoadedAgain() throws {
        let network = FakeNetwork()
        let manager = network.manager()
        try manager.applyRules(blockedDomains: ["a.com"], allowedDomains: [], isAllowListActive: false)
        network.loadFails.withLock { $0 = true }
        #expect(throws: PacketFilterManager.PFError.self) {
            try manager.applyRules(blockedDomains: ["b.com"], allowedDomains: [], isAllowListActive: false)
        }
        network.loadFails.withLock { $0 = false }
        try manager.applyRules(blockedDomains: ["a.com"], allowedDomains: [], isAllowListActive: false)
        #expect(network.loads.withLock { $0.count } == 3)
    }

    /// `mask-api.icloud.com` answers from the same addresses as iCloud Drive, CloudKit, and sign-in.
    @Test(arguments: [false, true])
    func privateRelayIsBlockedWithoutTheAddressesICloudShares(isAllowListActive: Bool) throws {
        let relay = ["mask.icloud.com": "192.0.2.10", "mask-h2.icloud.com": "192.0.2.11", "mask.apple-dns.net": "192.0.2.12"]
        let shared = "192.0.2.20"
        let loaded = OSAllocatedUnfairLock(initialState: "")
        let manager = PacketFilterManager(resolve: { host in
            let address = host == "mask-api.icloud.com" ? shared : relay[host]
            return .init(addresses: address.map { [$0] } ?? [], failed: false)
        }, load: { rules in loaded.withLock { $0 = rules } })
        try manager.applyRules(blockedDomains: ["a.com"], allowedDomains: [], isAllowListActive: isAllowListActive)

        let rules = loaded.withLock { $0 }
        for address in relay.values {
            #expect(rules.contains("block return out quick proto tcp from any to \(address)\n"))
            #expect(rules.contains("block return out quick proto udp from any to \(address)\n"))
        }
        #expect(!rules.contains(shared))
    }

    /// One lookup returns only some of the relay's addresses, and a block can start while DNS is down.
    @Test(arguments: [false, true])
    func openPrivateRelayConnectionsAreCutWithoutKnowingTheirAddress(blocksOnlyAdultSites: Bool) throws {
        let loaded = OSAllocatedUnfairLock(initialState: "")
        let manager = PacketFilterManager(resolve: { _ in .init(addresses: [], failed: true) }, load: { rules in loaded.withLock { $0 = rules } })
        #expect(throws: PacketFilterManager.PFError.self) {
            try manager.applyRules(blockedDomains: blocksOnlyAdultSites ? [] : ["a.com"], allowedDomains: [], isAllowListActive: false,
                                   blocksAdultContent: blocksOnlyAdultSites)
        }
        let rules = loaded.withLock { $0 }.components(separatedBy: "\n")
        let relay = rules.filter { $0.contains("17.248.0.0/16") }
        try #require(relay.count == 3)
        #expect(relay[0].hasPrefix("block return out quick proto udp") && relay[0].hasSuffix("port 443"))
        // New TCP connections pass, because iCloud Drive and sign-in answer from the same ranges.
        #expect(relay[1].hasPrefix("pass out quick proto tcp") && relay[1].hasSuffix("flags S/SA keep state"))
        #expect(relay[2].hasPrefix("block return out quick proto tcp"))
        try expectValid(rules.joined(separator: "\n"))
    }

    @Test(arguments: [false, true])
    func googleSitesAreCutByConnectionNotByAddress(isAllowListActive: Bool) throws {
        let looked = OSAllocatedUnfairLock<[String]>(initialState: [])
        let loaded = OSAllocatedUnfairLock(initialState: "")
        let manager = PacketFilterManager(resolve: { host in
            looked.withLock { $0.append(host) }
            return .init(addresses: host.hasSuffix("a.com") ? ["192.0.2.1", "2001:db8::1"] : [], failed: false)
        }, load: { rules in loaded.withLock { $0 = rules } })
        try manager.applyRules(blockedDomains: ["youtube.com", "a.com"], allowedDomains: [], isAllowListActive: isAllowListActive)

        #expect(!looked.withLock { $0 }.contains { $0.contains("youtu") })
        let rules = loaded.withLock { $0 }
        #expect(rules.contains("block return out quick proto tcp from any to 192.0.2.1"))
        #expect(rules.contains("142.250.0.0/15"))
        #expect(rules.contains("2c0f:fb50::/32 } flags S/SA keep state") == !isAllowListActive)

        try expectValid(rules)
    }

    /// `pfctl -n` parses the rules without loading them, so it needs no root.
    private func expectValid(_ rules: String) throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try rules.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let pfctl = Process()
        pfctl.executableURL = URL(filePath: "/sbin/pfctl")
        pfctl.arguments = ["-n", "-f", file.path]
        pfctl.standardError = FileHandle.nullDevice
        try pfctl.runWithTimeout()
    }
}
