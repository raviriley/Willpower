//
//  DaemonSetupView.swift
//  Willpower
//
//  Setup sheet that guides user through daemon registration
//

import SwiftUI
import WillpowerKit

struct DaemonSetupView: View {
    @Bindable var daemonManager: DaemonManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 24) {
            // Icon
            Image(systemName: "shield.checkered")
                .font(.system(size: 64))
                .foregroundStyle(Color.accentColor)

            // Title
            Text("Install Background Helper")
                .font(.title)
                .fontWeight(.semibold)

            // Description
            Text("Willpower needs to run in the background to block websites.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal)

            // Status indicator
            DaemonStatusIndicatorView(
                health: daemonManager.health,
                statusDescription: daemonManager.statusDescription
            )

            // Error message
            if let error = daemonManager.lastError {
                DaemonErrorMessageView(error: error)
            }

            // Action buttons based on status
            actionButtons
                .disabled(daemonManager.isReinstalling)

            // Help text
            if daemonManager.health == .needsApproval {
                DaemonApprovalInstructionsView(maxWidth: .infinity)
            }
        }
        .padding(32)
        .frame(width: 450, height: 500)
        .onAppear {
            daemonManager.refreshStatus()
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 16) {
            if daemonManager.health == .unresponsive {
                Button(daemonManager.isReinstalling ? "Reinstalling…" : "Reinstall Background Helper") {
                    daemonManager.reinstall()
                }
                .buttonStyle(.borderedProminent)
            } else if daemonManager.health == .notInstalled {
                Button("Install Background Helper") {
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
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

#Preview {
    DaemonSetupView(daemonManager: DaemonManager())
}
