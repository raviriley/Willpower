import SwiftUI
import WillpowerKit

struct ScheduleEditorView: View {
    @State var draft: ScheduleDraft
    /// When the lock would end if the user saved now. Nil shows no warning.
    let lockEnd: (ScheduleDraft) -> Date?
    let onSave: (ScheduleDraft) -> Void
    var onDelete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    private var title: String { draft.isNew ? "New Schedule" : "Schedule" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Starts", selection: time(\.startHour, \.startMinute), displayedComponents: .hourAndMinute)
                    DatePicker("Ends", selection: time(\.endHour, \.endMinute), displayedComponents: .hourAndMinute)
                } header: {
                    #if os(macOS)
                    Text(title)
                    #endif
                } footer: {
                    if draft.endsNextDay { Text("Ends the next day.") }
                }
                Section("Days") {
                    WeekdayPicker(selectedDays: $draft.window.weekdays)
                        .frame(maxWidth: .infinity)
                }
                Section {
                    Toggle("Schedule On", isOn: $draft.isEnabled)
                } footer: {
                    TimelineView(.everyMinute) { _ in
                        if let end = lockEnd(draft) {
                            Label("These hours include now. When you save, the list is locked until \(formattedEnd(end)).", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                }
                if let onDelete, !draft.isNew {
                    Button("Delete Schedule", role: .destructive) {
                        Haptic.tap.play()
                        onDelete()
                        dismiss()
                    }
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            .frame(width: 420, height: 440)
            #else
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Haptic.tap.play()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Haptic.tap.play()
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(!draft.isValid)
                }
            }
        }
    }

    private func time(_ hour: WritableKeyPath<ScheduleBasedTrigger.ScheduleWindow, Int>,
                      _ minute: WritableKeyPath<ScheduleBasedTrigger.ScheduleWindow, Int>) -> Binding<Date> {
        // A fixed day, so a daylight saving change today cannot shift the hour.
        Binding(
            get: {
                Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: draft.window[keyPath: hour], minute: draft.window[keyPath: minute])) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                draft.window[keyPath: hour] = parts.hour ?? 0
                draft.window[keyPath: minute] = parts.minute ?? 0
            }
        )
    }
}
