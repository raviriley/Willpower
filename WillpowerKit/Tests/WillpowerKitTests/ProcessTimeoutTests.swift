import Foundation
import Testing
@testable import WillpowerKit

struct ProcessTimeoutTests {
    @Test func sleepingCommandTimesOut() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["10"]
        let start = ContinuousClock.now

        #expect(throws: (any Error).self) { try process.runWithTimeout(0.1) }
        #expect(start.duration(to: .now) < .seconds(2))
        #expect(!process.isRunning)
    }

    @Test func nonzeroExitThrows() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/false")

        let error = #expect(throws: (any Error).self) { try process.runWithTimeout() }
        #expect((error as? NSError)?.code == 1)
    }

    @Test func returnsCapturedOutput() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/printf")
        process.arguments = ["hello\\n"]
        process.standardOutput = Pipe()

        #expect(try process.runWithTimeout() == Data("hello\n".utf8))
    }
}
