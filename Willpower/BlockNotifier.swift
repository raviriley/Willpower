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
                ? "Only sites in \(name) are now allowed"
                : "\(name) is now blocked"
            if let expiry = block.expiresAt {
                let dateStyle: Date.FormatStyle.DateStyle = Calendar.current.isDateInToday(expiry) ? .omitted : .abbreviated
                content.body = "\(action) until \(expiry.formatted(date: dateStyle, time: .shortened))"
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

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
