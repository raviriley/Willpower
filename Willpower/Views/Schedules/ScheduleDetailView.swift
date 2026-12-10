//
//  ScheduleDetailView.swift
//  Willpower
//
//  Created by Ravi Riley on 1/2/26.
//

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

    private func hourBinding(start: Bool) -> Binding<Int> {
        Binding(
            get: {
                let hour = start ? window.startHour : window.endHour
                return hour % 12 == 0 ? 12 : hour % 12
            },
            set: { hour in
                let previous = start ? window.startHour : window.endHour
                let converted = hour % 12 + (previous < 12 ? 0 : 12)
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

    /// Get the current schedule from viewModel (always fresh)
    var schedule: (blocklist: BlocklistConfig, trigger: TriggerConfig)? {
        viewModel.selectedSchedule
    }

    /// Check if this schedule's time window is currently active
    var isScheduleActive: Bool {
        guard let trigger = schedule?.trigger else { return false }
        let evaluator = TriggerEvaluator()
        let result = evaluator.evaluateTrigger(trigger, visitRecords: [])
        return result.isActive
    }

    /// Check if this is an overnight schedule
    var isOvernightSchedule: Bool {
        let startMinutes = window.startHour * 60 + window.startMinute
        let endMinutes = window.endHour * 60 + window.endMinute
        return startMinutes > endMinutes
    }

    var body: some View {
        Group {
            if let schedule {
                Form {
                    Section(schedule.blocklist.mode == .allow ? "Allowlist" : "Blocklist") {
                        LabeledContent("Name", value: schedule.blocklist.name)
                        LabeledContent("Domains", value: "\(schedule.blocklist.domains.count)")
                    }

                    // Active schedule indicator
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

                    // Time Range Section
                    Section("Time Range") {
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
                            GridRow {
                                // Start time
                                HStack(spacing: 4) {
                                    Picker("Hour", selection: hourBinding(start: true)) {
                                        ForEach(1...12, id: \.self) {
                                            Text("\($0)").tag($0)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 50)

                                    Text(":")
                                        .foregroundStyle(.secondary)

                                    Picker("Minute", selection: $window.startMinute) {
                                        ForEach([0, 15, 30, 45], id: \.self) {
                                            Text(String(format: "%02d", $0)).tag($0)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 50)

                                    Picker("AM/PM", selection: periodBinding(start: true)) {
                                        Text("AM").tag(true)
                                        Text("PM").tag(false)
                                    }
                                    .labelsHidden()
                                    .frame(width: 55)
                                }

                                // Arrow
                                Image(systemName: "arrow.right")
                                    .foregroundStyle(.tertiary)
                                    .font(.title3)

                                // End time
                                HStack(spacing: 4) {
                                    Picker("Hour", selection: hourBinding(start: false)) {
                                        ForEach(1...12, id: \.self) {
                                            Text("\($0)").tag($0)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 50)

                                    Text(":")
                                        .foregroundStyle(.secondary)

                                    Picker("Minute", selection: $window.endMinute) {
                                        ForEach([0, 15, 30, 45], id: \.self) {
                                            Text(String(format: "%02d", $0)).tag($0)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 50)

                                    Picker("AM/PM", selection: periodBinding(start: false)) {
                                        Text("AM").tag(true)
                                        Text("PM").tag(false)
                                    }
                                    .labelsHidden()
                                    .frame(width: 55)
                                }
                            }
                        }

                        if isOvernightSchedule {
                            Label("Overnight schedule (ends next day)", systemImage: "moon.stars")
                                .font(.caption)
                                .foregroundStyle(.blue)
                        }
                    }

                    // Days Section
                    Section("Days") {
                        WeekdayPicker(selectedDays: $window.weekdays)
                        if let daysError { Text(daysError).font(.caption).foregroundStyle(.red) }

                        Text("The \(schedule.blocklist.mode == .allow ? "allowlist" : "blocklist") will automatically activate during this time window on the selected days.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    // Delete Section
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
        viewModel.selection = .schedules(nil)
    }
}

#Preview {
    ScheduleDetailView(viewModel: WillpowerViewModel())
}
