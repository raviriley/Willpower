#if os(macOS)
import Foundation
import ServiceManagement

public enum DaemonHealth: Equatable, Sendable {
    case notInstalled
    case needsApproval
    case running
    case unresponsive

    public static func derive(status: SMAppService.Status, heartbeat: Date?, now: Date = Date()) -> Self {
        if let heartbeat, now.timeIntervalSince(heartbeat) < 15 {
            return .running
        }
        switch status {
        case .notRegistered, .notFound:
            return .notInstalled
        case .requiresApproval:
            return .needsApproval
        case .enabled:
            return .unresponsive
        @unknown default:
            return .unresponsive
        }
    }

    /// The message to show when registering the helper fails, or nil when the
    /// error means it is already registered.
    public static func registrationMessage(for error: Error) -> String? {
        let error = error as NSError
        guard error.domain == "SMAppServiceErrorDomain" else { return error.localizedDescription }
        switch error.code {
        case kSMErrorAlreadyRegistered:
            return nil
        case kSMErrorLaunchDeniedByUser:
            return "Willpower is turned off in System Settings > General > Login Items. Turn it on, then refresh status."
        case kSMErrorInvalidSignature:
            return "This copy of Willpower is not signed correctly. Download Willpower again."
        case kSMErrorAuthorizationFailure:
            return "macOS did not allow the background helper. Try again, and approve it if macOS asks."
        case kSMErrorJobPlistNotFound, kSMErrorInvalidPlist:
            return "The background helper is missing from this copy of Willpower. Download Willpower again."
        default:
            return "\(error.localizedDescription) (code \(error.code))"
        }
    }
}
#endif
