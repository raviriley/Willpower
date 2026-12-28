import SwiftUI
import WillpowerKit
import WillpowerSync

/// Shown with the switch, in setup and in Settings.
let appUninstallNote = "Blocks you from deleting Willpower. iOS only allows all or nothing, so no app can be deleted when this is on."

struct SettingsView: View {
    let model: PhoneModel

    var body: some View {
        Form {
            AccessWarning(model: model)

            Section {
                Picker(selection: Binding(get: { model.settings.commitmentDelay }, set: { setCommitmentDelay($0) })) {
                    CommitmentChoices(current: model.settings.commitmentDelay)
                } label: {
                    Label("Commitment", systemImage: "hourglass")
                }
                if model.settings.commitmentDelay > 0 || model.state.commitmentDelay > 0 {
                    Toggle(isOn: Binding(get: { model.preventsAppDeletion }, set: { model.setAppDeletionPrevented($0) })) {
                        Label("Prevent App Uninstall", systemImage: "trash.slash")
                    }
                }
                Toggle(isOn: Binding(get: { model.settings.emergencyUnlockEnabled }, set: { model.setEmergencyUnlockEnabled($0) })) {
                    Label("Emergency Unlock", systemImage: "lifepreserver")
                }
                ForEach(model.state.pendingChanges.filter(\.isSetting)) { change in
                    PendingChangeRow(title: change.title(in: model.state), change: change) { model.undo(change) }
                }
                NavigationLink(value: HomeView.Page.guide) {
                    Label("Make It Harder to Turn Off", systemImage: "lock.shield")
                }
            } header: {
                Text("Protection")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("With Commitment on, you have to wait before you can remove something from a blocklist, turn off a schedule, or turn off Commitment. You can block more right away.")
                    if model.settings.commitmentDelay > 0 && model.preventsAppDeletion { Text(appUninstallNote) }
                    Text(emergencyUnlockNote(isSyncOn: model.isSyncOn))
                }
            }

            Section {
                NavigationLink(value: HomeView.Page.siteApps) {
                    Label("Apps for Websites", systemImage: "app.badge.checkmark")
                }
            } footer: {
                Text("Blocks an app whenever its website is blocked.")
            }

            AllowlistSettings(isEnabled: Binding(get: { model.settings.allowlistsEnabled }, set: { model.setAllowlistsEnabled($0) }))

            Section {
                Toggle(isOn: Binding(get: { model.isSyncOn }, set: { model.setSync($0) })) {
                    Label("Sync with iCloud", systemImage: "icloud")
                }
                if model.isSyncOn { SyncStatusRows(status: model.cloudSync.status, devices: model.otherDevices) }
            } header: {
                Text("Devices")
            } footer: {
                Text("Shares lists, schedules, and blocks with your Mac and other devices through your private iCloud storage. Turn it on for each device.")
            }

            Section("About") {
                LabeledContent("Version", value: Bundle.main.shortVersion)
                Link("Willpower for Mac", destination: URL(string: "https://willpowerapp.com")!)
                Link("Report a Bug", destination: URL(string: "https://willpowerapp.com/bug-report")!)
                Link("View on GitHub", destination: URL(string: "https://github.com/raviriley/Willpower")!)
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func setCommitmentDelay(_ seconds: Int) {
        Haptic.selection.play()
        model.setCommitmentDelay(seconds)
    }
}

private extension PendingChange {
    /// Home lists every waiting change. This screen shows only its own.
    var isSetting: Bool {
        switch target {
        case .commitmentDelay, .emergencyUnlock, .appDeletion: true
        case .list, .trigger, .dailyReset: false
        }
    }
}
