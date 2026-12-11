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
}
