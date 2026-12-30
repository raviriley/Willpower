import SwiftUI

/// What a touch feels like, by what it means. iOS plays these only while System Haptics is on in Settings.
/// Switches and wheel pickers play their own. A Mac has nothing for a click, so there they do nothing.
@MainActor enum Haptic {
    /// A button was pressed.
    case tap
    /// One of several choices was turned on or off.
    case selection
    /// Something the user asked for is done.
    case success
    /// A locked block started. A light click and then a heavy one, like a bolt.
    case lock
    /// What the user entered or asked for did not work.
    case error

    func play() {
        #if os(iOS)
        switch self {
        case .tap: Self.press.impactOccurred()
        case .selection: Self.choice.selectionChanged()
        case .success: Self.outcome.notificationOccurred(.success)
        case .error: Self.outcome.notificationOccurred(.error)
        case .lock:
            Self.click.impactOccurred(intensity: 0.6)
            Task {
                try? await Task.sleep(for: .milliseconds(110))
                Self.thud.impactOccurred()
            }
        }
        #endif
    }

    #if os(iOS)
    private static let press = UIImpactFeedbackGenerator(style: .light)
    private static let choice = UISelectionFeedbackGenerator()
    private static let outcome = UINotificationFeedbackGenerator()
    private static let click = UIImpactFeedbackGenerator(style: .rigid)
    private static let thud = UIImpactFeedbackGenerator(style: .heavy)
    #endif
}
