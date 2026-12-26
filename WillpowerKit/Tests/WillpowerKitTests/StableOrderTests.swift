import Foundation
import Testing
@testable import WillpowerKit

struct StableOrderTests {
    @Test func aSetLoadedAgainKeepsItsOrder() throws {
        let saved = try JSONEncoder().encode(Set((1...12).map { "app \($0)" }))
        // Kept together, because a new set can reuse the memory and the order of one that is gone.
        let loads = try (0..<50).map { _ in try JSONDecoder().decode(Set<String>.self, from: saved) }
        #expect(Set(loads.map { Array($0) }).count > 1)
        #expect(Set(loads.map(\.inStableOrder)).count == 1)
        #expect(Set(loads[0].inStableOrder) == loads[0])
    }
}
