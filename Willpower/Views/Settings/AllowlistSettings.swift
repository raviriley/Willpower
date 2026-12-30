import SwiftUI

/// The switch that lets the user create allowlists. Turning it on first explains what they do.
struct AllowlistSettings: View {
    @Binding var isEnabled: Bool
    @State private var isExplaining = false

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { isEnabled || isExplaining },
                set: { if $0 { isExplaining = true } else { isEnabled = false } }
            )) {
                Label("Allowlists", systemImage: "checkmark.shield")
            }
            // On the row, because a sheet on the section is also added to its footer and then doesn't open.
            .sheet(isPresented: $isExplaining) { AllowlistDisclaimer { isEnabled = true } }
        } footer: {
            Text("An allowlist blocks every website except the ones on it. Turning this off keeps the allowlists you have.")
        }
    }
}

struct AllowlistDisclaimer: View {
    let onAccept: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 20) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Before You Use Allowlists")
                        .font(.title.bold())
                    Text("An allowlist blocks every website except the ones on it. That includes every one you forget to add.")
                    point("desktopcomputer", "On a Mac, apps can't use the web either",
                          "Chat apps, app updates, and photos in Messages can stop working until the block ends.")
                    point("iphone", "On iPhone and iPad, only websites are blocked",
                          "Apps still open, including Messages. Web pages inside apps are blocked, so signing in to an app can fail.")
                    point("lock", "A locked allowlist can't be turned off",
                          "Add the websites you need for work, banking, and travel before you start one.")
                    point("clock", "Try it unlocked first",
                          "Run a new allowlist without the lock and add the websites you missed.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 12) {
                Button {
                    Haptic.tap.play()
                    onAccept()
                    dismiss()
                } label: {
                    Text("I Understand")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Button("Cancel") {
                    Haptic.tap.play()
                    dismiss()
                }
                    .buttonStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 460, height: 500)
        #endif
        .interactiveDismissDisabled()
    }

    private func point(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.orange)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(text)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
