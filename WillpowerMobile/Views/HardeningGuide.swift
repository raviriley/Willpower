import SwiftUI

/// What the app cannot do by itself, said plainly.
struct HardeningGuide: View {
    let model: PhoneModel

    var body: some View {
        List {
            Section {
                status(model.isAuthorized, "Screen Time access is on", "Without it, Willpower can't block anything.")
                status(model.areAppsKept, "You can't delete apps", "Every locked block does this. To keep it on between blocks, turn on Commitment and Prevent App Uninstall.")
            }

            Section {
                if #available(iOS 26.4, *) {
                    steps("Lock Screen Time with a passcode you don't know", passcodeSteps)
                } else {
                    steps("Lock Screen Time with a passcode you don't know",
                          ["Update this device to iOS 26.4 or later. Before that, the passcode doesn't protect an app's access."])
                }
            } footer: {
                Text("This is the strongest protection. Without a passcode, you can turn off Willpower's access in Settings, and that ends every block. The rest of Settings keeps working.")
            }

            if #available(iOS 26, *) {
                Section {
                    steps("Leave Settings during a locked block", automationSteps)
                    // Not documented. Where it is unknown, Shortcuts just opens.
                    Link("Create the Automation", destination: URL(string: "shortcuts://create-automation")!)
                } footer: {
                    Text("Use this if nobody can keep a passcode for you. During a locked block, opening Settings brings you back to Willpower. Settings still shows for a moment, so you can get past this.")
                }
            }

            Section {
                Text("If you turn off access, your synced devices show it and your Mac reminds you every day.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Make It Harder to Turn Off")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var passcodeSteps: [String] {
        var path = "Lock Screen Time Settings"
        if #available(iOS 27, *) { path = "Passcode & Management > \(path)" }
        return [
            "Hand this device to someone you trust.",
            "They open Settings > Screen Time > \(path) and choose a passcode. For recovery they use their own Apple Account, not yours.",
            "In Screen Time, they also turn on Content & Privacy Restrictions. Without it, the passcode doesn't protect Willpower.",
            "To check, open Apps With Screen Time Access in Screen Time and try to turn off Willpower. It should ask for the passcode. If Settings > Apps > Willpower has a Screen Time switch, check that too.",
        ]
    }

    private var automationSteps: [String] {
        [
            "Create an automation in Shortcuts and pick App at the bottom of the list.",
            "Choose Settings, Is Opened, and Run Immediately. Then tap Next.",
            "Pick Willpower, then Return to Willpower. It works only during a locked block.",
            "Add the Shortcuts app to your blocklists. Otherwise you can turn this off during a block.",
        ]
    }

    private func steps(_ title: String, _ steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline) {
                    if steps.count > 1 { Text("\(index + 1).").monospacedDigit() }
                    Text(step)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func status(_ isDone: Bool, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isDone ? .green : .secondary)
                .accessibilityLabel(isDone ? "Done" : "Not done")
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
