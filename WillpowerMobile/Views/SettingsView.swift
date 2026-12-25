import SwiftUI
import WillpowerKit
import WillpowerSync

struct SettingsView: View {
    let model: PhoneModel

    var body: some View {
        NavigationStack {
            Form {
                AccessWarning(model: model)

                Section {
                    Picker(selection: Binding(get: { model.settings.commitmentDelay }, set: { model.setCommitmentDelay($0) })) {
                        CommitmentChoices(current: model.settings.commitmentDelay)
                    } label: {
                        Label("Commitment", systemImage: "hourglass")
                    }
                    Toggle(isOn: Binding(get: { model.settings.emergencyUnlockEnabled }, set: { model.setEmergencyUnlockEnabled($0) })) {
                        Label("Emergency Unlock", systemImage: "lifepreserver")
                    }
                    ForEach(model.state.pendingChanges) { change in
                        PendingChangeRow(title: change.title(in: model.state), change: change) { model.undo(change) }
                    }
                    NavigationLink {
                        HardeningGuide(model: model)
                    } label: {
                        Label("Make It Harder to Turn Off", systemImage: "lock.shield")
                    }
                } header: {
                    Text("Protection")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("With Commitment on, a change that loosens a list or schedule waits before it takes effect. So does turning Commitment off. Stricter changes apply right away. While it is on, no app can be deleted from this device.")
                        Text("Emergency Unlock ends one locked block a week, after a 30-minute wait.")
                    }
                }

                Section {
                    Toggle(isOn: Binding(get: { model.isSyncOn }, set: { model.setSync($0) })) {
                        Label("Sync with iCloud", systemImage: "icloud")
                    }
                    if model.isSyncOn { SyncStatusRows(status: model.cloudSync.status, devices: model.otherDevices) }
                } header: {
                    Text("Devices")
                } footer: {
                    Text("Shares lists, schedules, and blocks with your Mac and other devices through your private iCloud storage. Turn it on there too.")
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.shortVersion)
                    Link("Willpower for Mac", destination: URL(string: "https://willpowerapp.com")!)
                    Link("Report a Bug", destination: URL(string: "https://willpowerapp.com/bug-report")!)
                    Link("View on GitHub", destination: URL(string: "https://github.com/raviriley/Willpower")!)
                }
            }
            .navigationTitle("Settings")
        }
    }
}

/// What the app cannot do by itself, said plainly.
struct HardeningGuide: View {
    let model: PhoneModel

    var body: some View {
        List {
            Section {
                step(model.isAuthorized, "Screen Time access is on", "Willpower blocks through Screen Time. Without access it blocks nothing.")
                step(model.isGuarded, "Deleting apps is blocked", "This applies during a locked block, and always with Commitment on.")
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Give someone else the Screen Time passcode")
                        .font(.headline)
                    Text("1. Hand this device to someone you trust.")
                    Text("2. They open Settings > Screen Time > Lock Screen Time Settings.")
                    Text("3. They choose a passcode and keep it to themselves.")
                }
                .padding(.vertical, 4)
            } footer: {
                Text("Anyone who can open Settings can turn off Screen Time access for Willpower, and iOS gives no app a way to prevent that. A passcode you don't know closes some of the ways to do it. If access is turned off, your other synced devices show it.")
            }
        }
        .navigationTitle("Harder to Turn Off")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ isDone: Bool, _ title: String, _ detail: String) -> some View {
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
