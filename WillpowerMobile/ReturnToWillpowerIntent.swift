import AppIntents
import WillpowerKit

/// For a Shortcuts automation that runs when Settings opens. iOS lets no app create that automation, and it
/// can watch an app but not one page in it. `HardeningGuide` explains how to set it up.
struct ReturnToWillpowerIntent: ForegroundContinuableIntent {
    static let title: LocalizedStringResource = "Return to Willpower"
    static let description = IntentDescription("Opens Willpower while a locked block runs. Does nothing at other times.")
    @available(iOS 26, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult {
        let state = try PhoneStore.load().state
        guard state.hasHeldBlock(at: Date().addingTimeInterval(state.clockOffset)) else { return .result() }
        if #available(iOS 26, *) {
            try await continueInForeground(alwaysConfirm: false)
        } else {
            // Before iOS 26, the system asks before it opens the app.
            throw needsToContinueInForegroundError()
        }
        return .result()
    }
}

/// Offers the action by name when someone creates the automation, so nobody has to build a shortcut for it.
struct WillpowerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ReturnToWillpowerIntent(), phrases: ["Return to \(.applicationName)"],
                    shortTitle: "Return to Willpower", systemImageName: "shield.fill")
    }
}
