import SwiftUI
import WillpowerKit
import WillpowerSync

/// Settings that make blocks harder to escape, and the changes still waiting because of them.
struct CommitmentSection: View {
    let viewModel: WillpowerViewModel

    var body: some View {
        Section {
            Picker(selection: Binding(
                get: { viewModel.requestedCommitmentDelay },
                set: { viewModel.setCommitmentDelay($0) }
            )) {
                CommitmentChoices(current: viewModel.requestedCommitmentDelay)
            } label: {
                Label("Commitment", systemImage: "hourglass")
            }

            Toggle(isOn: Binding(
                get: { viewModel.requestedEmergencyUnlock },
                set: { viewModel.setEmergencyUnlockEnabled($0) }
            )) {
                Label("Emergency Unlock", systemImage: "lifepreserver")
            }

            ForEach(viewModel.pendingChanges) { change in
                PendingChangeRow(title: change.title(in: viewModel.daemonState), change: change) { viewModel.undo(change) }
            }
        } header: {
            Text("Protection")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("With Commitment on, a change that loosens a list, schedule, or trigger waits before it takes effect. So does turning Commitment off. Stricter changes apply right away.")
                Text("Emergency Unlock ends one locked block a week, after a 30-minute wait.")
            }
        }
        .disabled(!viewModel.isDaemonRunning)
    }
}

struct SyncSection: View {
    let viewModel: WillpowerViewModel

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { viewModel.isSyncOn }, set: { viewModel.setSync($0) })) {
                Label("Sync with iCloud", systemImage: "icloud")
            }
            .disabled(!CloudSync.isSupportedByBuild && !viewModel.isSyncOn)

            if viewModel.isSyncOn {
                SyncStatusRows(status: viewModel.cloudSync.status, devices: viewModel.otherDevices)
            }
        } header: {
            Text("Devices")
        } footer: {
            Text(CloudSync.isSupportedByBuild
                 ? "Shares lists, schedules, triggers, and blocks with your other devices through your private iCloud storage."
                 : "This copy of Willpower was built without iCloud.")
        }
    }
}
