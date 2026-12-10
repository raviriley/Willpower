//
//  WeekdayPicker.swift
//  Willpower
//
//  Created by Ravi Riley on 12/29/25.
//

import SwiftUI
import WillpowerKit

struct WeekdayPicker: View {
    @Binding var selectedDays: Set<Int>

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                ForEach(WeekdayName.all) { day in
                    Button {
                        if selectedDays.contains(day.id) {
                            selectedDays.remove(day.id)
                        } else {
                            selectedDays.insert(day.id)
                        }
                    } label: {
                        Text(day.veryShort)
                            .font(.system(.body, weight: .medium))
                            .frame(width: 36, height: 36)
                            .background(selectedDays.contains(day.id) ? Color.accentColor : Color.secondary.opacity(0.2))
                            .foregroundStyle(selectedDays.contains(day.id) ? .white : .primary)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(day.short)
                }
            }

            // Presets
            HStack(spacing: 16) {
                Button("Weekdays") {
                    selectedDays = ScheduleBasedTrigger.ScheduleWindow.weekdaysOnly
                }
                Button("Weekends") {
                    selectedDays = ScheduleBasedTrigger.ScheduleWindow.weekendsOnly
                }
                Button("Every Day") {
                    selectedDays = ScheduleBasedTrigger.ScheduleWindow.everyday
                }
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }
}

#Preview {
    @Previewable @State var selectedDays: Set<Int> = [2, 3, 4, 5, 6]

    WeekdayPicker(selectedDays: $selectedDays)
        .padding()
}
