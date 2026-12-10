import SwiftUI
import WillpowerKit

struct DaemonSetupPanel: View {
    enum Presentation {
        case sheet
        case onboarding
    }

    @Bindable var daemonManager: DaemonManager
    let presentation: Presentation
    let onFinish: () -> Void
    let onSetUpLater: () -> Void

    var body: some View {
        Group {
            switch presentation {
            case .sheet:
                VStack(spacing: 24) {
                    header
                    actionButtons
                        .disabled(daemonManager.isReinstalling)
                    if daemonManager.health == .needsApproval {
                        DaemonApprovalInstructionsView(maxWidth: .infinity)
                    }
                    setUpLater
                }
                .padding(32)
                .frame(width: 450, height: 500)
            case .onboarding:
                VStack(spacing: 24) {
                    Spacer()
                    header
                    if daemonManager.health == .needsApproval {
                        DaemonApprovalInstructionsView(maxWidth: 350)
                    }
                    Spacer()
                    VStack(spacing: 12) {
                        actionButtons
                            .controlSize(.large)
                            .disabled(daemonManager.isReinstalling)
                        setUpLater
                    }
                    .padding(.bottom, 32)
                }
            }
        }
        .onAppear { daemonManager.refreshStatus() }
    }

    @ViewBuilder
    private var header: some View {
        Image(systemName: "shield.checkered")
            .font(.system(size: 64))
            .foregroundStyle(presentation == .onboarding && daemonManager.health == .running ? Color.green : Color.accentColor)

        Text(presentation == .onboarding && daemonManager.health == .running ? "Background Helper Installed" : "Install Background Helper")
            .font(presentation == .sheet ? .title : .title2)
            .fontWeight(.semibold)

        Text("Willpower needs to run in the background to block websites.")
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .padding(.horizontal, presentation == .sheet ? nil : 48)

        DaemonStatusIndicatorView(
            health: daemonManager.health,
            statusDescription: daemonManager.statusDescription
        )

        if let error = daemonManager.lastError {
            DaemonErrorMessageView(error: error)
        }
    }

    @ViewBuilder
    private var setUpLater: some View {
        if daemonManager.health != .running {
            VStack(spacing: 8) {
                Text("New blocks won't be enforced until the helper is running. Finish setup in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Set up later", action: onSetUpLater)
                    .buttonStyle(.bordered)
            }
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 16) {
            if daemonManager.health == .unresponsive {
                Button(daemonManager.isReinstalling ? "Reinstalling…" : "Reinstall Background Helper") {
                    daemonManager.reinstall()
                }
                .buttonStyle(.borderedProminent)
            } else if daemonManager.health == .notInstalled {
                Button(daemonManager.lastError == nil ? "Install Background Helper" : "Retry Installation") {
                    daemonManager.register()
                }
                .buttonStyle(.borderedProminent)
            } else if daemonManager.health == .needsApproval {
                Button("Open System Settings") {
                    daemonManager.openSystemSettings()
                }
                .buttonStyle(.borderedProminent)

                Button("Refresh Status") {
                    daemonManager.refreshStatus()
                }
                .buttonStyle(.bordered)
            } else if daemonManager.health == .running {
                Button(presentation == .sheet ? "Done" : "Continue") {
                    onFinish()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}
