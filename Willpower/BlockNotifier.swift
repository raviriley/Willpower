import Foundation
import UserNotifications
import WillpowerKit

@MainActor
final class BlockNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = BlockNotifier()

    private let center = UNUserNotificationCenter.current()

    private override init() {
        super.init()
        center.delegate = self
    }

    func requestAuthorization() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    func isDenied() async -> Bool {
        await center.notificationSettings().authorizationStatus == .denied
    }

    func post(_ transition: BlockTransition, name: String) {
        let content = UNMutableNotificationContent()
        switch transition {
        case .started(let block):
            content.title = "Block started"
            let action = block.mode == .allow
                ? "Only websites in \(name) are now allowed"
                : "\(name) is now blocked"
            if let expiry = block.expiresAt {
                content.body = "\(action) until \(formattedEnd(expiry))"
            } else {
                content.body = action
            }
        case .ended(let block):
            content.title = block.mode == .allow ? "Allowlist ended" : "Block ended"
            content.body = block.mode == .allow
                ? "\(name) has ended"
                : "\(name) is no longer blocked"
        }
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func postBlockingIsOff(on device: SyncedDevice) {
        let content = UNMutableNotificationContent()
        content.title = "Blocking is off on \(device.name)"
        content.body = "Willpower lost its Screen Time access there. Open Willpower on that device to turn it back on."
        content.sound = .default
        // The same identifier replaces yesterday's warning instead of adding another.
        center.add(UNNotificationRequest(identifier: "blocking-off-\(device.id)", content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
