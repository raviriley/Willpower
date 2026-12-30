import SwiftUI
import WillpowerKit

/// A change that waits out the commitment period, with the way back.
struct PendingChangeRow: View {
    let title: String
    let appliesAt: Date
    let onUndo: () -> Void

    init(title: String, appliesAt: Date, onUndo: @escaping () -> Void) {
        self.title = title
        self.appliesAt = appliesAt
        self.onUndo = onUndo
    }

    init(title: String, change: PendingChange, onUndo: @escaping () -> Void) {
        self.init(title: title, appliesAt: change.appliesAt, onUndo: onUndo)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hourglass")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text("Takes effect \(formattedEnd(appliesAt))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Undo") {
                Haptic.tap.play()
                onUndo()
            }
            .ignoresTapsOnRow()
        }
        .padding(.vertical, 2)
    }
}

extension View {
    /// On the iPhone, a tap anywhere in a list row presses a button in it that has no style of its own.
    @ViewBuilder func ignoresTapsOnRow() -> some View {
        #if os(iOS)
        buttonStyle(.borderless)
        #else
        self
        #endif
    }
}
