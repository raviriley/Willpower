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
}
