import Foundation
import ServiceManagement
import Testing
@testable import WillpowerKit

struct DaemonHealthTests {
    private let now = Date(timeIntervalSince1970: 1_000)

    @Test func freshHeartbeatOverridesEveryRegistrationStatus() {
        for status: SMAppService.Status in [.notRegistered, .notFound, .requiresApproval, .enabled] {
            #expect(DaemonHealth.derive(status: status, heartbeat: now.addingTimeInterval(-14), now: now) == .running)
            #expect(DaemonHealth.derive(status: status, heartbeat: now.addingTimeInterval(14), now: now) == .running)
        }
    }

    /// A heartbeat from the future is what a stopped helper leaves behind when the clock goes back.
    @Test func absentExpiredOrFutureHeartbeatRequiresRecovery() {
        for heartbeat in [nil, now.addingTimeInterval(-15), now.addingTimeInterval(-60), now.addingTimeInterval(15), now.addingTimeInterval(3_600)] {
            #expect(DaemonHealth.derive(status: .notRegistered, heartbeat: heartbeat, now: now) == .notInstalled)
            #expect(DaemonHealth.derive(status: .notFound, heartbeat: heartbeat, now: now) == .notInstalled)
            #expect(DaemonHealth.derive(status: .requiresApproval, heartbeat: heartbeat, now: now) == .needsApproval)
            #expect(DaemonHealth.derive(status: .enabled, heartbeat: heartbeat, now: now) == .unresponsive)
        }
    }

    @Test func registrationErrorsExplainWhatToDo() {
        let error = { (code: Int) in NSError(domain: "SMAppServiceErrorDomain", code: code) }
        #expect(DaemonHealth.registrationMessage(for: error(kSMErrorAlreadyRegistered)) == nil)
        #expect(DaemonHealth.registrationMessage(for: error(kSMErrorLaunchDeniedByUser))?.contains("Login Items") == true)
        #expect(DaemonHealth.registrationMessage(for: error(kSMErrorInvalidSignature))?.contains("signed") == true)
        #expect(DaemonHealth.registrationMessage(for: error(kSMErrorInternalFailure))?.contains("code 2") == true)
        let other = NSError(domain: NSPOSIXErrorDomain, code: 1)
        #expect(DaemonHealth.registrationMessage(for: other) == other.localizedDescription)
    }
}
