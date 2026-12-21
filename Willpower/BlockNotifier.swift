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
            if let expiry = block.expiresAt {
                content.body = "\(name) is now blocked until \(expiry.formatted(date: .omitted, time: .shortened))"
            } else {
                content.body = "\(name) is now blocked"
            }
        case .ended:
            content.title = "Block ended"
            content.body = "\(name) is no longer blocked"
        }
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
