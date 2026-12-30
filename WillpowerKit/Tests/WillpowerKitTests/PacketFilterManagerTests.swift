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
        #expect(rules.contains("flags S/SA keep state") == !isAllowListActive)

        // `pfctl -n` parses the rules without loading them, so it needs no root.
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
