import SwiftUI
import WillpowerKit

struct ScheduleListView: View {
    @Bindable var viewModel: WillpowerViewModel
    @State private var newSchedule: NewSchedule?

    private struct NewSchedule: Identifiable {
        let listId: UUID
        let draft = ScheduleDraft()
        var id: UUID { draft.id }
    }

    var body: some View {
        List(selection: Binding(
            get: { viewModel.selectedScheduleId },
            set: { viewModel.selectedScheduleId = $0 }
        )) {
            ForEach(viewModel.blocklists) { blocklist in
                let schedules = viewModel.scheduleTriggers(for: blocklist)
                if !schedules.isEmpty {
                    Section(blocklist.name) {
                        ForEach(schedules) { trigger in
                            ScheduleRowView(
                                trigger: trigger,
                                blocklist: blocklist,
                                viewModel: viewModel
                            )
                            .tag(ScheduleSelection(blocklistId: blocklist.id, triggerId: trigger.id))
                            .contextMenu {
                                Button("Delete", role: .destructive) {
                                    viewModel.removeSchedule(triggerId: trigger.id, from: blocklist)
                                }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle("Schedules")
        .sheet(item: $newSchedule) { new in
            ScheduleEditorView(draft: new.draft, lockEnd: { viewModel.lockEnd(saving: $0, in: new.listId) }, onSave: { draft in
                viewModel.saveSchedule(draft, in: new.listId)
                viewModel.selectedScheduleId = ScheduleSelection(blocklistId: new.listId, triggerId: draft.id)
            })
        }
        .toolbar {
            ToolbarItem {
                Menu {
                    scheduleMenuContent
                } label: {
                    Label("Add Schedule", systemImage: "plus")
                }
                .disabled(viewModel.blocklists.isEmpty)
            }
        }
        .overlay {
            if viewModel.allScheduleTriggers.isEmpty {
                ContentUnavailableView {
                    Label("No Schedules", systemImage: "calendar.badge.clock")
                } description: {
                    Text("A schedule starts a blocklist or allowlist at the times you pick.")
                } actions: {
                    if !viewModel.blocklists.isEmpty {
                        Menu("Add Schedule") {
                            scheduleMenuContent
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Text("Create a list first")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var scheduleMenuContent: some View {
        if !viewModel.regularBlocklists.isEmpty {
            Section("Blocklists") {
                ForEach(viewModel.regularBlocklists) { blocklist in
                    Button(blocklist.name) {
                        createNewSchedule(for: blocklist)
                    }
                }
            }
        }
        if !viewModel.allowLists.isEmpty {
            Section("Allowlists") {
                ForEach(viewModel.allowLists) { blocklist in
                    Button(blocklist.name) {
                        createNewSchedule(for: blocklist)
                    }
                }
            }
        }
    }

    private func createNewSchedule(for blocklist: BlocklistConfig) {
        guard viewModel.canChangeConfiguration() else { return }
        newSchedule = NewSchedule(listId: blocklist.id)
    }
}

struct ScheduleRowView: View {
    let trigger: TriggerConfig
    let blocklist: BlocklistConfig
    let viewModel: WillpowerViewModel

    var body: some View {
        TimelineView(.everyMinute) { context in
            let isActive = trigger.isOn(at: context.date.addingTimeInterval(viewModel.clockOffset))
            HStack {
                Image(systemName: isActive ? "clock.badge.checkmark.fill" : "calendar.badge.clock")
                    .foregroundStyle(isActive ? Color.green : (trigger.isEnabled ? Color.accentColor : Color.gray))
                    .font(.title2)

                VStack(alignment: .leading, spacing: 4) {
                    if let schedule = trigger.scheduleBased {
                        ForEach(schedule.windows) { window in
                            HStack {
                                Text(window.timeRangeDescription)
                                    .font(.subheadline)
                                Text(window.weekdaysDescription)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if isActive {
                        Text("Currently active")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    }
                }

                Spacer()
            }
            .padding(.vertical, 4)
        }
    }
}

#Preview {
    ScheduleListView(viewModel: WillpowerViewModel())
}
