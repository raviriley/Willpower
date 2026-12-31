import SwiftUI
import WillpowerKit
import WillpowerSync

/// Settings that make blocks harder to escape, and the changes still waiting because of them.
struct CommitmentSection: View {
    let viewModel: WillpowerViewModel

    var body: some View {
        Section {
            CommitmentPicker(seconds: Binding(
                get: { viewModel.requestedCommitmentDelay },
                set: { viewModel.setCommitmentDelay($0) }
            ))

            Toggle(isOn: Binding(
                get: { viewModel.requestedEmergencyUnlock },
                set: { viewModel.setEmergencyUnlockEnabled($0) }
            )) {
                Label("Emergency Unlock", systemImage: "lifepreserver")
            }

            if viewModel.requestedEmergencyUnlock {
                EmergencyUnlockWaitPicker(seconds: Binding(
                    get: { viewModel.requestedEmergencyUnlockWait },
                    set: { viewModel.setEmergencyUnlockWait($0) }
                ))
            }

            ForEach(viewModel.pendingChanges) { change in
                PendingChangeRow(title: change.title(in: viewModel.daemonState), change: change) { viewModel.undo(change) }
            }
        } header: {
            Text("Protection")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("With Commitment on, you have to wait before you can remove something from a blocklist, turn off a schedule or trigger, or turn off Commitment. You can block more right away.")
                Text(emergencyUnlockNote(wait: viewModel.requestedEmergencyUnlockWait, isSyncOn: viewModel.isSyncOn))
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
