import SwiftUI
import WillpowerKit
#if os(iOS)
import CoreHaptics
#endif

/// Deleting takes a long hold, so nobody does it on impulse.
struct HoldToDeleteButton: View {
    let title: String
    let onHeld: () -> Void

    private static let seconds = 20

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHolding = false
    /// Only for drawing the bar. The task below decides when the hold is over.
    @State private var start = Date.now
    @State private var secondsLeft = Self.seconds
    @State private var timesHeld = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .foregroundStyle(isEnabled ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            ZStack(alignment: .leading) {
                Text("Press and hold for \(Self.seconds) seconds")
                    .foregroundStyle(.secondary)
                    .opacity(isHolding ? 0 : 1)
                HStack {
                    TimelineView(.animation(paused: !isHolding)) { frame in
                        ProgressView(value: min(max(frame.date.timeIntervalSince(start) / Double(Self.seconds), 0), 1))
                            .tint(.red)
                    }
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
        .onLongPressGesture(minimumDuration: .infinity, maximumDistance: 80) { } onPressingChanged: { isPressed in
            if isPressed { hold() } else { isHolding = false }
        }
        .task(id: isHolding) {
            guard isHolding else { return }
            let start = ContinuousClock.now
            for second in 1...Self.seconds {
                // Counts from the start, so late wake-ups don't add up to a longer hold.
                try? await Task.sleep(until: start + .seconds(second), clock: .continuous)
                guard !Task.isCancelled else { return }
                secondsLeft = Self.seconds - second
            }
            timesHeld += 1
            onHeld()
            isHolding = false
        }
        .task(id: isHolding) {
            if isHolding { await Rumble.play(for: Double(Self.seconds)) }
        }
        .sensoryFeedback(.warning, trigger: timesHeld)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(isHolding ? "\(secondsLeft) seconds left" : "")
        .accessibilityHint(isHolding ? "Stops" : "Waits \(Self.seconds) seconds, then asks you to confirm")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if isHolding { isHolding = false } else { hold() } }
    }

    private func hold() {
        guard isEnabled else { return }
        start = .now
        secondsLeft = Self.seconds
        isHolding = true
    }
}

/// A vibration that grows from faint to full strength, and stops at once when its task is cancelled.
@MainActor private enum Rumble {
    #if os(iOS)
    static func play(for seconds: Double) async {
        guard let engine = try? start(for: seconds) else { return }
        try? await Task.sleep(for: .seconds(seconds))
        try? await engine.stop()
    }

    private static func start(for seconds: Double) throws -> CHHapticEngine? {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return nil }
        let engine = try CHHapticEngine()
        engine.playsHapticsOnly = true
        try engine.start()
        // iOS plays one continuous event for up to 30 seconds.
        let rumble = CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.1),
        ], relativeTime: 0, duration: seconds)
        // Strength starts where it can just be felt and grows faster toward the end. It also gets a little sharper.
        let pattern = try CHHapticPattern(events: [rumble], parameterCurves: [
            curve(.hapticIntensityControl, [0.2, 0.3, 0.45, 0.68, 1], over: seconds),
            curve(.hapticSharpnessControl, [0, 0.4], over: seconds),
        ])
        try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        return engine
    }

    private static func curve(_ id: CHHapticDynamicParameter.ID, _ values: [Float], over seconds: Double) -> CHHapticParameterCurve {
        let step = seconds / Double(values.count - 1)
        return CHHapticParameterCurve(parameterID: id, controlPoints: values.enumerated().map {
            CHHapticParameterCurve.ControlPoint(relativeTime: Double($0.offset) * step, value: $0.element)
        }, relativeTime: 0)
    }
    #else
    /// A trackpad only has taps of one strength, so they come closer together instead.
    static func play(for seconds: Double) async {
        let start = ContinuousClock.now
        while !Task.isCancelled {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            let progress = min((ContinuousClock.now - start) / .seconds(seconds), 1)
            try? await Task.sleep(for: .seconds(0.3 - 0.25 * progress))
        }
    }
    #endif
}

/// The last step before a list is deleted. Cancel is the easy choice.
struct DeleteConfirmation: View {
    let list: BlocklistConfig
    let now: Date
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var message: String {
        let days = list.daysKept(at: now)
        let age = days >= 10 ? "You've had this \(list.mode == .block ? "blocklist" : "allowlist") for \(days) days. " : ""
        return age + "This is when you use your willpower."
    }

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 8) {
                Text("Are you sure?")
                    .font(.title.bold())
                Text(message)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 20) {
                // No haptic of its own, because the list's page closes with one.
                Button("I'm Sure") {
                    dismiss()
                    onDelete()
                }
                .buttonStyle(.plain)
                .font(.footnote)
                .foregroundStyle(.secondary)
                Button {
                    Haptic.tap.play()
                    dismiss()
                } label: {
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
