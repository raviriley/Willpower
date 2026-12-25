import SwiftUI
import WillpowerKit

struct ScheduleDetailView: View {
    @Bindable var viewModel: WillpowerViewModel

    @State private var window = ScheduleBasedTrigger.ScheduleWindow(
        startHour: 9, startMinute: 0, endHour: 17, endMinute: 0,
        weekdays: ScheduleBasedTrigger.ScheduleWindow.weekdaysOnly
    )

    @State private var isShowingDeleteConfirmation = false
    @State private var daysError: String?

    private var uses12Hour: Bool { Locale.current.uses12HourClock }

    private func hourBinding(start: Bool) -> Binding<Int> {
        Binding(
            get: {
                let hour = start ? window.startHour : window.endHour
                guard uses12Hour else { return hour }
                return hour % 12 == 0 ? 12 : hour % 12
            },
            set: { hour in
                let previous = start ? window.startHour : window.endHour
                let converted = uses12Hour ? hour % 12 + (previous < 12 ? 0 : 12) : hour
                if start { window.startHour = converted }
                else { window.endHour = converted }
            }
        )
    }

    private func periodBinding(start: Bool) -> Binding<Bool> {
        Binding(
            get: { (start ? window.startHour : window.endHour) < 12 },
            set: { isAM in
                let previous = start ? window.startHour : window.endHour
                let converted = previous % 12 + (isAM ? 0 : 12)
                if start { window.startHour = converted }
                else { window.endHour = converted }
            }
        )
    }

    private func timeFields(start: Bool) -> some View {
        HStack(spacing: 4) {
            Picker("Hour", selection: hourBinding(start: start)) {
                ForEach(uses12Hour ? Array(1...12) : Array(0...23), id: \.self) { hour in
                    Text(uses12Hour ? "\(hour)" : String(format: "%02d", hour)).tag(hour)
                }
            }
            .labelsHidden()
            .frame(width: 50)

            Text(":")
                .foregroundStyle(.secondary)

            Picker("Minute", selection: start ? $window.startMinute : $window.endMinute) {
                ForEach([0, 15, 30, 45], id: \.self) {
                    Text(String(format: "%02d", $0)).tag($0)
                }
            }
            .labelsHidden()
            .frame(width: 50)

            if uses12Hour {
                Picker("AM/PM", selection: periodBinding(start: start)) {
                    Text("AM").tag(true)
                    Text("PM").tag(false)
                }
                .labelsHidden()
                .frame(width: 55)
            }
        }
    }

    var schedule: (blocklist: BlocklistConfig, trigger: TriggerConfig)? {
        viewModel.selectedSchedule
    }

    var isOvernightSchedule: Bool {
        let startMinutes = window.startHour * 60 + window.startMinute
        let endMinutes = window.endHour * 60 + window.endMinute
        return startMinutes > endMinutes
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let schedule {
                let isScheduleActive = TriggerEvaluator().evaluateTrigger(schedule.trigger, visitRecords: [], now: context.date.addingTimeInterval(viewModel.clockOffset)).isActive
                Form {
                    Section(schedule.blocklist.mode == .allow ? "Allowlist" : "Blocklist") {
                        LabeledContent("Name", value: schedule.blocklist.name)
                        LabeledContent(schedule.blocklist.mode == .allow ? "Allows" : "Blocks",
                                       value: schedule.blocklist.hasContent ? schedule.blocklist.contentSummary : "Nothing yet")
                    }

                    if let change = viewModel.pendingChange(forList: schedule.blocklist.id) {
                        Section {
                            PendingChangeRow(title: "Part of this list is waiting to loosen", change: change) { viewModel.undo(change) }
                        } footer: {
                            Text("Until then the stricter schedule stays on.")
                                .foregroundStyle(.secondary)
                        }
                    }

                    if isScheduleActive {
                        Section {
                            HStack(spacing: 12) {
                                Image(systemName: "clock.badge.checkmark.fill")
                                    .foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Schedule is Currently Active")
                                        .font(.headline)
                                    Text("Changes will take effect after the current window ends.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section("Time Range") {
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
                            GridRow {
                                timeFields(start: true)

                                Image(systemName: "arrow.right")
                                    .foregroundStyle(.tertiary)
                                    .font(.title3)

                                timeFields(start: false)
                            }
                        }

                        if isOvernightSchedule {
                            Label("Overnight schedule (ends next day)", systemImage: "moon.stars")
                                .font(.caption)
                                .foregroundStyle(.blue)
                        }
                    }

                    Section("Days") {
                        WeekdayPicker(selectedDays: $window.weekdays)
                        if let daysError { Text(daysError).font(.caption).foregroundStyle(.red) }

                        Text("The \(schedule.blocklist.mode == .allow ? "allowlist" : "blocklist") will automatically activate during this time window on the selected days.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Section {
                        Button("Delete Schedule", role: .destructive) {
                            isShowingDeleteConfirmation = true
                        }
                    }
                }
                .formStyle(.grouped)
                .navigationTitle("Schedule")
                .onChange(of: window) { _, _ in saveIfValid() }
                .alert("Delete Schedule?", isPresented: $isShowingDeleteConfirmation) {
                    Button("Cancel", role: .cancel) { }
                    Button("Delete", role: .destructive) {
                        deleteSchedule()
                    }
                } message: {
                    Text("Are you sure you want to delete this schedule? This cannot be undone.")
                }
            } else {
                ContentUnavailableView(
                    "Select a Schedule",
                    systemImage: "calendar.badge.clock",
                    description: Text("Choose a schedule to view or edit")
                )
            }
        }
        .onChange(of: viewModel.selectedScheduleId?.triggerId) { _, _ in
            loadScheduleData()
        }
        .onChange(of: schedule?.trigger.scheduleBased?.windows.first) { _, saved in
            // Another device may have changed the schedule.
            if let saved, daysError == nil, saved != window { loadScheduleData() }
        }
        .onAppear {
            loadScheduleData()
        }
    }

    private func loadScheduleData() {
        if let trigger = schedule?.trigger,
           let scheduleConfig = trigger.scheduleBased,
           let window = scheduleConfig.windows.first {
            self.window = window
            daysError = nil
        }
    }

    private func saveIfValid() {
        guard let schedule,
              let savedWindow = schedule.trigger.scheduleBased?.windows.first else { return }
        daysError = window.weekdays.isEmpty ? "Select at least one day. The previous days were kept." : nil
        var windowToSave = window
        if windowToSave.weekdays.isEmpty { windowToSave.weekdays = savedWindow.weekdays }
        guard windowToSave != savedWindow else { return }
        let newSchedule = ScheduleBasedTrigger(windows: [windowToSave])

        viewModel.updateSchedule(
            triggerId: schedule.trigger.id,
            in: schedule.blocklist,
            newSchedule: newSchedule
        )
    }

    private func deleteSchedule() {
        guard let schedule else { return }
        viewModel.removeSchedule(triggerId: schedule.trigger.id, from: schedule.blocklist)
        viewModel.selectedScheduleId = nil
    }
}

#Preview {
    ScheduleDetailView(viewModel: WillpowerViewModel())
}
