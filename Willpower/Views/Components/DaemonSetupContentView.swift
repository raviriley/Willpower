//
//  DaemonSetupContentView.swift
//  Willpower
//
//  Shared daemon setup UI components used by both DaemonSetupView and OnboardingView.
//

import SwiftUI
import WillpowerKit

// MARK: - Daemon Status Color

func daemonStatusColor(for health: DaemonHealth) -> Color {
    switch health {
    case .running:
        return .green
    case .needsApproval:
        return .orange
    case .notInstalled, .unresponsive:
        return .red
    }
}

// MARK: - Status Indicator

/// Status indicator showing daemon health.
struct DaemonStatusIndicatorView: View {
    let health: DaemonHealth
    let statusDescription: String

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(daemonStatusColor(for: health))
                .frame(width: 10, height: 10)
            Text(statusDescription)
                .font(.headline)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 16)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Error Message

/// Error message display for daemon setup errors
struct DaemonErrorMessageView: View {
    let error: String

    var body: some View {
        Label(error, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.red)
            .font(.callout)
            .padding()
            .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Approval Instructions

/// Instructions shown when daemon needs system settings approval
struct DaemonApprovalInstructionsView: View {
    var maxWidth: CGFloat? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("After clicking 'Open System Settings':")
                .font(.callout)
                .fontWeight(.medium)

            VStack(alignment: .leading, spacing: 8) {
                instructionRow(number: 1, text: "Go to **General** > **Login Items**")
                instructionRow(number: 2, text: "Find **Willpower** under 'Allow in the Background'")
                instructionRow(number: 3, text: "Toggle it **ON**")
                instructionRow(number: 4, text: "Click **Refresh Status**")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: maxWidth, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func instructionRow(number: Int, text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number).")
                .fontWeight(.semibold)
                .frame(width: 20, alignment: .trailing)
            Text(text)
        }
    }
}
