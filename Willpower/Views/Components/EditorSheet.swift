import SwiftUI

/// The frame of a sheet that edits a list or trigger. Nothing counts until the user clicks Save.
struct EditorSheet<Content: View>: View {
    let title: String
    let hasChanges: Bool
    let canSave: Bool
    var notices: [EditorNotice] = []
    /// Returns false to keep the sheet open.
    let onSave: () -> Bool
    @ViewBuilder let content: Content

    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingDiscard = false

    var body: some View {
        VStack(spacing: 0) {
            // Return adds what is typed in a field, so Save has no shortcut that could catch it.
            HStack {
                Button("Cancel") { if hasChanges { isConfirmingDiscard = true } else { dismiss() } }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") { if onSave() { dismiss() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
            .controlSize(.large)
            .overlay { Text(title).font(.headline) }
            .padding(16)
            Divider()
            if !notices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(notices, id: \.text) { notice in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: notice.icon)
                                .frame(width: 18)
                                .accessibilityHidden(true)
                            Text(notice.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(notice.color)
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                Divider()
            }
            Form { content }
                .formStyle(.grouped)
        }
        .frame(width: 520, height: 620)
        .interactiveDismissDisabled(hasChanges)
        .confirmationDialog("Discard your changes?", isPresented: $isConfirmingDiscard) {
            Button("Discard Changes", role: .destructive) { dismiss() }
        }
    }
}

/// A line above the form that stays in view while the form scrolls.
struct EditorNotice {
    let text: String
    let icon: String
    let color: Color

    static func error(_ text: String) -> Self { Self(text: text, icon: "xmark.circle.fill", color: .red) }
    static func warning(_ text: String) -> Self { Self(text: text, icon: "exclamationmark.triangle.fill", color: .orange) }
    static func commitment(_ text: String) -> Self { Self(text: text, icon: "hourglass", color: .secondary) }
}
