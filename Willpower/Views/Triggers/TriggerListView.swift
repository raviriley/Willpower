import SwiftUI
import WillpowerKit

struct TriggerListView: View {
    @Bindable var viewModel: WillpowerViewModel

    @State private var triggerToDelete: IndependentTrigger?
    @State private var isShowingDeleteConfirmation = false

    var body: some View {
        List(selection: Binding(
            get: { viewModel.selectedTriggerId },
            set: { viewModel.selectedTriggerId = $0 }
        )) {
            ForEach(viewModel.independentTriggers) { trigger in
                TriggerRowView(trigger: trigger, viewModel: viewModel)
                    .tag(trigger.id)
                    .contextMenu {
                        Button(trigger.isEnabled ? "Disable" : "Enable") {
                            var updated = trigger
                            updated.isEnabled.toggle()
                            viewModel.updateIndependentTrigger(updated)
                        }
                        Divider()
                        Button("Delete", role: .destructive) {
                            triggerToDelete = trigger
                            isShowingDeleteConfirmation = true
                        }
                    }
            }
            ForEach(viewModel.pendingTriggerDeletions) { change in
                PendingChangeRow(title: change.title(in: viewModel.daemonState), change: change) { viewModel.undo(change) }
                    .selectionDisabled()
            }
        }
        .listStyle(.inset)
        .navigationTitle("Triggers")
        .toolbar {
            ToolbarItem {
                Button {
                    createNewTrigger()
                } label: {
                    Label("Add Trigger", systemImage: "plus")
                }
            }
        }
        .alert("Delete Trigger?", isPresented: $isShowingDeleteConfirmation, presenting: triggerToDelete) { trigger in
            Button("Cancel", role: .cancel) {
                triggerToDelete = nil
            }
            Button("Delete", role: .destructive) {
                viewModel.deleteIndependentTrigger(trigger)
                triggerToDelete = nil
            }
        } message: { trigger in
            Text("Are you sure you want to delete \"\(trigger.name)\"? This will also delete all visit history. \(deletionNote(commitmentDelay: viewModel.commitmentDelay))")
        }
        .overlay {
            if viewModel.independentTriggers.isEmpty && viewModel.pendingTriggerDeletions.isEmpty {
                ContentUnavailableView {
                    Label("No Triggers", systemImage: "eye.trianglebadge.exclamationmark")
                } description: {
                    Text("A trigger blocks a website or starts a list after you visit a page too many times in a day.")
                } actions: {
                    Button("Add Trigger") {
                        createNewTrigger()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func createNewTrigger() {
        let defaultPattern = URLPattern(
            pattern: "example.com",
            associatedDomain: "example.com"
        )
        let newTrigger = IndependentTrigger(
            name: "New Trigger",
            urlPatterns: [defaultPattern],
            maxVisits: 5,
            blockDurationSeconds: 3600
        )
        viewModel.createIndependentTrigger(newTrigger)
        viewModel.selectedTriggerId = newTrigger.id
    }
}

struct TriggerRowView: View {
    let trigger: IndependentTrigger
    let viewModel: WillpowerViewModel

    var isActive: Bool {
        !viewModel.activeBlocks(for: trigger).isEmpty
    }

    var totalVisits: Int {
        trigger.urlPatterns.reduce(0) { sum, pattern in
            if let record = viewModel.visitRecords.first(where: { $0.patternId == pattern.id }) {
                return sum + record.visitCount
            }
            return sum
        }
    }

    var body: some View {
        HStack {
            Image(systemName: isActive ? "eye.trianglebadge.exclamationmark.fill" : "eye.trianglebadge.exclamationmark")
                .foregroundStyle(isActive ? Color.green : (trigger.isEnabled ? Color.accentColor : Color.gray))
                .font(.title2)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(trigger.name)
                        .font(.headline)

                    if !trigger.isEnabled {
                        Text("Disabled")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.2))
                            .clipShape(Capsule())
                    }
                }

                HStack(spacing: 6) {
                    Text("\(totalVisits)/\(trigger.maxVisits) visits")
                        .font(.caption)
                        .foregroundStyle(visitCountColor(current: totalVisits, max: trigger.maxVisits))

                    Text("→")
                        .font(.caption)
                        .foregroundStyle(.tertiary)

                    if isActive {
                        Text("blocking")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else {
                        Text("block for \(formatDuration(trigger.blockDurationSeconds))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    TriggerListView(viewModel: WillpowerViewModel())
}
