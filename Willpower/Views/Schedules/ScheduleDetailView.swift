import SwiftUI
import WillpowerKit

struct ScheduleDetailView: View {
    let viewModel: WillpowerViewModel

    @State private var editedSchedule: ScheduleDraft?
    @State private var isShowingDeleteConfirmation = false

    var body: some View {
        if let schedule = viewModel.selectedSchedule {
            detail(schedule.trigger, of: schedule.blocklist)
        } else {
            ContentUnavailableView(
                "Select a Schedule",
                systemImage: "calendar.badge.clock",
                description: Text("Choose a schedule to view or edit")
            )
        }
    }

    private func detail(_ trigger: TriggerConfig, of list: BlocklistConfig) -> some View {
        TimelineView(.everyMinute) { context in
            Form {
                Section(list.mode == .allow ? "Allowlist" : "Blocklist") {
                    LabeledContent("Name", value: list.name)
                    LabeledContent(list.mode == .allow ? "Allows" : "Blocks",
                                   value: list.hasContent ? list.contentSummary : "Nothing yet")
                }

                if let change = viewModel.pendingChange(forList: list.id) {
                    Section {
                        PendingChangeRow(title: "Your change to this list", change: change) { viewModel.undo(change) }
                    } footer: {
                        Text("Until then, the old schedule stays on.")
                            .foregroundStyle(.secondary)
                    }
                }

                if trigger.isOn(at: context.date.addingTimeInterval(viewModel.clockOffset)) {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.badge.checkmark.fill")
                                .foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Schedule is Currently Active")
                                    .font(.headline)
                                Text("Editing it doesn't end the block that is running.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("Schedule") {
                    ForEach(trigger.scheduleBased?.windows ?? []) { window in
                        LabeledContent(window.weekdaysDescription, value: window.timeRangeDescription)
                    }
                    if !trigger.isEnabled { LabeledContent("Status", value: "Off") }
                    Button("Edit Schedule…") { editedSchedule = ScheduleDraft(trigger) }
                }

                Section {
                    Button("Delete Schedule", role: .destructive) {
                        isShowingDeleteConfirmation = true
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Schedule")
        }
        .sheet(item: $editedSchedule) { draft in
            ScheduleEditorView(draft: draft, lockEnd: { viewModel.lockEnd(saving: $0, in: list.id) }, onSave: { viewModel.saveSchedule($0, in: list.id) })
        }
        .alert("Delete Schedule?", isPresented: $isShowingDeleteConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) {
                viewModel.removeSchedule(triggerId: trigger.id, from: list)
                viewModel.selectedScheduleId = nil
            }
        } message: {
            Text("Are you sure you want to delete this schedule? \(deletionNote(commitmentDelay: viewModel.commitmentDelay))")
        }
    }
}

#Preview {
    ScheduleDetailView(viewModel: WillpowerViewModel())
}
