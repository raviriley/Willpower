import SwiftUI
import WillpowerKit

struct SetupView: View {
    enum Step { case welcome, access, sync, commitment }

    let model: PhoneModel
    let onFinish: () -> Void
    @State var step = Step.welcome
    @State private var delay = 86_400
    @State private var preventsAppDeletion = true
    @State private var isAsking = false

    var body: some View {
        Group {
            if step == .access { accessPage } else { centeredPage }
        }
        .padding(24)
        .frame(maxWidth: 520)
        .animation(.default, value: step)
    }

    /// Equal space above and below puts the copy in the middle, where iOS shows the real alert.
    private var accessPage: some View {
        VStack(spacing: 24) {
            ViewThatFits(in: .vertical) {
                page("hourglass.badge.plus", "Allow Screen Time Access", "Your screen time data never leaves your device.")
                page(nil, "Allow Screen Time Access", "Your screen time data never leaves your device.")
            }
            .frame(maxHeight: .infinity)
            ScreenTimeAlertCopy {
                isAsking = true
                Task {
                    if !model.isAuthorized { await model.requestAuthorization() }
                    isAsking = false
                    // Also after a refusal. The app keeps a warning on screen until access is on.
                    step = .sync
                }
            }
            // Points at the real Continue button, while iOS dims this screen behind its alert.
            Image(systemName: "arrow.up")
                .font(.system(size: 72, weight: .heavy))
                .foregroundStyle(.tint)
                .brightness(0.25)
                .symbolEffect(.bounce.up, options: .repeat(.continuous), isActive: isAsking)
                .opacity(isAsking ? 1 : 0)
                .accessibilityHidden(true)
                .frame(width: ScreenTimeAlertCopy.continueWidth)
                .frame(width: ScreenTimeAlertCopy.width - 2 * ScreenTimeAlertCopy.inset, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var centeredPage: some View {
        VStack(spacing: 24) {
            Spacer()
            switch step {
            case .welcome:
                page("shield.fill", "Take Back Your Time",
                     "Willpower blocks the apps and websites that distract you. A locked block can't be turned off until its time is up.")
            case .access:
                EmptyView()
            case .sync:
                page("macbook.and.iphone", "Block Everywhere at Once",
                     "Share lists and blocks with your Mac through your private iCloud storage. A block you start on one device starts on the others.")
            case .commitment:
                page("hourglass", "Commit Now, Not in a Weak Moment") { CommitmentSentence(delay: $delay) }
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Prevent App Uninstall", isOn: $preventsAppDeletion)
                    if preventsAppDeletion {
                        Text(appUninstallNote)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            buttons
        }
    }

    private func page(_ icon: String?, _ title: String, _ text: String) -> some View {
        page(icon, title) { Text(text) }
    }

    private func page(_ icon: String?, _ title: String, @ViewBuilder text: () -> some View) -> some View {
        VStack(spacing: 16) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.title.bold())
            text()
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private var buttons: some View {
        VStack(spacing: 12) {
            switch step {
            case .welcome:
                mainButton("Get Started") { step = .access }
            case .access:
                EmptyView()
            case .sync:
                mainButton("Turn On Sync") {
                    model.setSync(true)
                    step = .commitment
                }
                Button("Not Now") { step = .commitment }
            case .commitment:
                mainButton("Turn On Commitment") {
                    model.setAppDeletionPrevented(preventsAppDeletion)
                    model.setCommitmentDelay(delay)
                    finish()
                }
                Button("Not Now", action: finish)
            }
        }
    }

    private func finish() {
        onFinish()
        model.hasFinishedSetup = true
    }

    private func mainButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}

/// Copies the alert iOS shows after Continue, so the real Continue button appears in the same place.
/// The sizes and words come from that alert on iOS 26 and 27.
private struct ScreenTimeAlertCopy: View {
    static let width: CGFloat = 320
    static let inset: CGFloat = 16
    private static let gap: CGFloat = 8
    static let continueWidth = (width - 2 * inset - gap) / 2

    let onContinue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 7) {
                Text("“Willpower” Would Like to Access Screen Time")
                    .font(.headline)
                Text("Providing “Willpower” access to Screen Time may allow it to see your activity data, restrict content, and limit the usage of apps and websites.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            HStack(spacing: Self.gap) {
                Button(action: onContinue) {
                    label("Continue")
                        .background(Color(.tertiarySystemFill), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                label("Don’t Allow")
                    .foregroundStyle(.white)
                    .background(.blue, in: .capsule)
                    .opacity(0.4)
                    .accessibilityHidden(true)
            }
        }
        .padding(EdgeInsets(top: 22, leading: Self.inset, bottom: Self.inset, trailing: Self.inset))
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 36))
    }

    private func label(_ title: String) -> some View {
        Text(title)
            .fontWeight(.medium)
            .frame(maxWidth: .infinity, minHeight: 48)
    }
}
