import SwiftUI
import ServiceManagement
import WillpowerKit

enum OnboardingStep: Int, CaseIterable {
    case welcome = 0
    case daemonSetup = 1
    case commitment = 2
    case createBlocklist = 3

    var title: String {
        switch self {
        case .welcome: return "Welcome to Willpower"
        case .daemonSetup: return "Install Background Helper"
        case .commitment: return "Make It Stick"
        case .createBlocklist: return "Create Your First Blocklist"
        }
    }
}

struct OnboardingView: View {
    @Bindable var viewModel: WillpowerViewModel
    @Bindable var daemonManager: DaemonManager
    let onComplete: () -> Void

    @State private var currentStep: OnboardingStep = .welcome

    var body: some View {
        VStack(spacing: 0) {
            progressIndicator
                .padding(.top, 24)
                .padding(.bottom, 16)

            Divider()

            Group {
                switch currentStep {
                case .welcome:
                    WelcomeStepView(onContinue: { currentStep = .daemonSetup })
                case .daemonSetup:
                    DaemonSetupStepView(
                        daemonManager: daemonManager,
                        onContinue: { currentStep = .commitment },
                        onSetUpLater: onComplete
                    )
                case .commitment:
                    CommitmentStepView(viewModel: viewModel, onContinue: { currentStep = .createBlocklist })
                case .createBlocklist:
                    CreateBlocklistStepView(
                        viewModel: viewModel,
                        onComplete: onComplete
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 550, height: 600)
        .background(.background)
    }

    private var progressIndicator: some View {
        HStack(spacing: 8) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { step in
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(stepColor(for: step))
                            .frame(width: 28, height: 28)

                        if step.rawValue < currentStep.rawValue {
                            Image(systemName: "checkmark")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                        } else {
                            Text("\(step.rawValue + 1)")
                                .font(.caption.bold())
                                .foregroundStyle(step == currentStep ? .white : .secondary)
                        }
                    }

                    if step == currentStep {
                        Text(step.title)
                            .font(.subheadline)
                            .fontWeight(.medium)
                    }

                    if step != OnboardingStep.allCases.last {
                        Rectangle()
                            .fill(step.rawValue < currentStep.rawValue ? Color.green : Color.secondary.opacity(0.3))
                            .frame(width: 40, height: 2)
                    }
                }
            }
        }
        .padding(.horizontal)
    }

    private func stepColor(for step: OnboardingStep) -> Color {
        if step.rawValue < currentStep.rawValue {
            return .green
        } else if step == currentStep {
            return .accentColor
        } else {
            return .secondary.opacity(0.3)
        }
    }
}

struct WelcomeStepView: View {
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            Image(systemName: "brain.head.profile")
                .font(.system(size: 80))
                .foregroundStyle(Color.accentColor)

            VStack(spacing: 16) {
                Text("Take Control of Your Attention")
                    .font(.title)
                    .fontWeight(.bold)
                    .multilineTextAlignment(.center)

                Text("Willpower blocks distracting websites and apps so you can focus on what matters.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            VStack(alignment: .leading, spacing: 12) {
                FeatureRow(icon: "list.bullet.rectangle", title: "Blocklists", description: "Group distracting sites and apps together")
                FeatureRow(icon: "calendar.badge.clock", title: "Schedules", description: "Automatic blocking during certain hours")
                FeatureRow(icon: "eye.trianglebadge.exclamationmark", title: "Visit Limits", description: "Block sites after too many visits")
                FeatureRow(icon: "lock.fill", title: "Locked Blocks", description: "Can't be bypassed until time's up, even if you delete the app")
            }
            .padding(.horizontal, 48)

            Spacer()

            Button("Get Started") {
                onContinue()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.bottom, 32)
        }
    }
}

struct FeatureRow: View {
    let icon: String
    let title: String
    let description: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct DaemonSetupStepView: View {
    @Bindable var daemonManager: DaemonManager
    let onContinue: () -> Void
    let onSetUpLater: () -> Void

    var body: some View {
        DaemonSetupPanel(daemonManager: daemonManager, presentation: .onboarding, onFinish: onContinue, onSetUpLater: onSetUpLater)
    }
}

struct CommitmentStepView: View {
    let viewModel: WillpowerViewModel
    let onContinue: () -> Void

    @State private var delay = 86_400

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            Image(systemName: "hourglass")
                .font(.system(size: 72))
                .foregroundStyle(Color.accentColor)

            VStack(spacing: 16) {
                Text("Decide Now, Not in a Weak Moment")
                    .font(.title)
                    .fontWeight(.bold)
                    .multilineTextAlignment(.center)

                Text("With Commitment on, making a list or schedule looser takes effect after a wait. So does turning Commitment off. Making them stricter works right away.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 48)

            Picker("Wait", selection: $delay) {
                CommitmentChoices(includesOff: false)
            }
            .frame(width: 200)

            Spacer()

            VStack(spacing: 12) {
                Button("Turn On Commitment") {
                    viewModel.setCommitmentDelay(delay)
                    onContinue()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Not Now", action: onContinue)
                    .buttonStyle(.link)
            }
            .padding(.bottom, 32)
        }
    }
}

struct CreateBlocklistStepView: View {
    @Bindable var viewModel: WillpowerViewModel
    let onComplete: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(.green)

            Text("Create Your First Blocklist")
                .font(.title)
                .fontWeight(.bold)

            VStack(spacing: 12) {
                Text("You're all set! Time to create your first list of sites and apps to block.")
                    .font(.body)
            }
            .padding(.horizontal, 48)

            Spacer()

            Button("Let's Go!") {
                onComplete()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.bottom, 32)
        }
    }
}

#Preview {
    OnboardingView(
        viewModel: WillpowerViewModel(),
        daemonManager: DaemonManager(),
        onComplete: {}
    )
}
