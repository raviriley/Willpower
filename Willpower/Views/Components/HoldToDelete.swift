import SwiftUI

/// Deleting takes a long hold, so nobody does it on impulse.
struct HoldToDeleteButton: View {
    let title: String
    let onHeld: () -> Void

    private static let seconds = 20
    private static let ticksPerSecond = 2

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHolding = false
    @State private var ticks = 0

    private var progress: Double { Double(ticks) / Double(Self.seconds * Self.ticksPerSecond) }
    private var secondsLeft: Int { Self.seconds - ticks / Self.ticksPerSecond }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .foregroundStyle(isEnabled ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            ZStack(alignment: .leading) {
                Text("Press and hold for \(Self.seconds) seconds")
                    .foregroundStyle(.secondary)
                    .opacity(isHolding ? 0 : 1)
                HStack {
                    ProgressView(value: progress)
                        .tint(.red)
                        .animation(.linear(duration: 1 / Double(Self.ticksPerSecond)), value: ticks)
                    Text("\(secondsLeft) s")
                        .monospacedDigit()
                }
                .opacity(isHolding ? 1 : 0)
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        // Only reports the press. The task below counts, so VoiceOver can start the same wait without holding.
        .onLongPressGesture(minimumDuration: .infinity, maximumDistance: 80) { } onPressingChanged: { isHolding = $0 && isEnabled }
        .task(id: isHolding) {
            ticks = 0
            guard isHolding else { return }
            let start = ContinuousClock.now
            for tick in 1...Self.seconds * Self.ticksPerSecond {
                // Counts from the start, so late wake-ups don't add up to a longer hold.
                try? await Task.sleep(until: start + .seconds(tick) / Self.ticksPerSecond, clock: .continuous)
                guard !Task.isCancelled else { return }
                ticks = tick
            }
            onHeld()
            isHolding = false
        }
        .sensoryFeedback(trigger: ticks) { _, new in
            guard new > 0 else { return nil }
            #if os(macOS)
            return .levelChange
            #else
            return secondsLeft > 0 ? .impact(flexibility: .solid, intensity: 0.4 + 0.6 * progress) : .warning
            #endif
        }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(isHolding ? "\(secondsLeft) seconds left" : "")
        .accessibilityHint(isHolding ? "Stops" : "Waits \(Self.seconds) seconds, then asks you to confirm")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isHolding = !isHolding && isEnabled }
    }
}

/// The last step before a list is deleted. Cancel is the easy choice.
struct DeleteConfirmation: View {
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 8) {
                Text("Are you sure?")
                    .font(.title.bold())
                Text("This is when you use your willpower.")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 20) {
                Button("I'm Sure") {
                    dismiss()
                    onDelete()
                }
                .buttonStyle(.plain)
                .font(.footnote)
                .foregroundStyle(.secondary)
                Button { dismiss() } label: {
                    Text("Cancel")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(maxWidth: 420)
        .presentationDetents([.height(230)])
    }
}
