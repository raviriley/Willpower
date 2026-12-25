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
                    if model.settings.commitmentDelay > 0 || model.state.commitmentDelay > 0 {
                        Toggle(isOn: Binding(get: { model.preventsAppDeletion }, set: { model.setAppDeletionPrevented($0) })) {
                            Label("Prevent Deleting Apps", systemImage: "trash.slash")
                        }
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
                        Text("With Commitment on, a change that loosens a list or schedule waits before it takes effect. So does turning Commitment off. Stricter changes apply right away.")
                        if model.state.commitmentDelay > 0 {
                            Text("Prevent Deleting Apps covers every app on this device, because iOS can't protect Willpower alone. During a locked block it is always on.")
                        }
                        Text(emergencyUnlockNote(isSyncOn: model.isSyncOn))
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
