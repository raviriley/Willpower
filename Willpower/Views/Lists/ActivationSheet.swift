import SwiftUI
import WillpowerKit

struct ActivationSheet: View {
    @Bindable var viewModel: WillpowerViewModel
    let listId: UUID
    let mode: BlocklistMode
    private var style: ListMode { .forMode(mode) }

    @Environment(\.dismiss) private var dismiss

    @State private var durationMinutes: Double = 60
    @State private var isLocked: Bool = true
    @State private var isLocalOnly = false

    var blocklist: BlocklistConfig? {
        viewModel.blocklists.first { $0.id == listId }
    }

    private var runningBlock: ActiveBlock? {
        guard let blocklist else { return nil }
        return viewModel.activeBlock(for: blocklist).flatMap { $0.expiresAt == nil ? nil : $0 }
    }

    private var closedSiteCount: Int {
        runningBlock == nil ? blocklist.map(viewModel.closedSiteCount(starting:)) ?? 0 : 0
    }

    private let minDuration: Double = 1
    private let maxDuration: Double = 1440

    private var durationSeconds: Int { Int(durationMinutes) * 60 }
    /// Rounds here, because a slider with a step draws a tick mark for each of the 1,440 minutes.
    private var wholeMinutes: Binding<Double> {
        Binding(get: { durationMinutes }, set: { durationMinutes = $0.rounded() })
    }

    var formattedDuration: String { formatDuration(durationSeconds) }

    var body: some View {
        Group {
            if let blocklist {
                activationContent(blocklist: blocklist)
            } else {
                ContentUnavailableView(
                    style.missingTitle,
                    systemImage: "exclamationmark.triangle",
                    description: Text(style.missingDescription)
                )
            }
        }
        .frame(width: 450, height: (viewModel.isSyncOn && runningBlock == nil ? 630 : 550) + (closedSiteCount > 0 ? 60 : 0))
    }

    @ViewBuilder
    private func activationContent(blocklist: BlocklistConfig) -> some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(systemName: mode == .block ? "shield.fill" : "checkmark.shield.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(mode == .block ? Color.red : style.tint)

                Text("\(runningBlock == nil ? "Activate" : "Extend") \(blocklist.name)")
                    .font(.title2)
                    .fontWeight(.semibold)

                if let runningBlock, let expiresAt = runningBlock.expiresAt {
                    Text("Current end: \(formattedEnd(expiresAt))")
                        .foregroundStyle(.secondary)
                    Text("New end: \(formattedEnd(expiresAt.addingTimeInterval(TimeInterval(durationSeconds))))")
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(mode == .block ? "Blocks" : "Allows only") \(blocklist.contentSummary)")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if closedSiteCount > 0 {
                        Text(closedSitesNote(closedSiteCount))
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Divider()

            Text(formattedDuration)
                .font(.system(size: 48, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .contentTransition(.numericText())
                .animation(.snappy, value: durationMinutes)

            VStack(spacing: 12) {
                Slider(value: wholeMinutes, in: minDuration...maxDuration) {
                    Text("Duration")
                } minimumValueLabel: {
                    Text("1m")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Text("24h")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tint(mode == .allow ? style.tint : nil)

                HStack(spacing: 8) {
                    ForEach([15, 30, 60, 120, 240, 480], id: \.self) { minutes in
                        Button(presetLabel(for: minutes)) {
                            withAnimation(.snappy) {
                                durationMinutes = Double(minutes)
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(Int(durationMinutes) == minutes ? style.tint : .secondary)
                        .controlSize(.small)
                    }
                }
            }
            .padding(.horizontal)

            if runningBlock == nil {
                GroupBox {
                    Toggle(isOn: $isLocked) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: isLocked ? "lock.fill" : "lock.open")
                                    .foregroundStyle(isLocked ? style.lockedTint : .secondary)
                                Text(style.lockLabel)
                                    .font(.headline)
                            }
                            Text(isLocked ? "You can't end it until its time is up" : "You can end it at any time")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                }
                .backgroundStyle(isLocked ? style.lockedTint.opacity(0.1) : Color.clear)

                if viewModel.isSyncOn {
                    GroupBox {
                        Toggle(isOn: $isLocalOnly) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Image(systemName: isLocalOnly ? "desktopcomputer" : "macbook.and.iphone")
                                        .foregroundStyle(.secondary)
                                    Text("This Mac Only")
                                        .font(.headline)
                                }
                                Text(isLocalOnly ? "The block starts only on this Mac" : "The block starts on all your devices")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.switch)
                    }
                }
            }

            if runningBlock?.isLocked == true {
                Text("You can't take back the extra time.")
                    .font(.callout)
                    .foregroundStyle(.orange.opacity(0.8))
            } else if runningBlock == nil && isLocked {
                Label(lockNote(hasEmergencyUnlock: viewModel.isEmergencyUnlockEnabled), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange.opacity(0.8))
            }

            Spacer()

            HStack(spacing: 16) {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.escape)
                .buttonStyle(.bordered)

                Button(runningBlock == nil ? style.startLabel : "Extend") {
                    activateAndDismiss()
                }
                .keyboardShortcut(.return)
                .buttonStyle(.borderedProminent)
                .tint(mode == .block ? (isLocked ? .red : .accentColor) : style.tint)
                .disabled(runningBlock == nil && !blocklist.hasContent)
            }
        }
        .padding(24)
    }

    private func presetLabel(for minutes: Int) -> String {
        if minutes < 60 {
            return "\(minutes)m"
        }
        return "\(minutes / 60)h"
    }

    private func activateAndDismiss() {
        guard let blocklist else { return }
        if runningBlock != nil {
            viewModel.extendBlock(blocklist, bySeconds: durationSeconds)
        } else {
            guard blocklist.hasContent else { return }
            viewModel.activateBlocklist(blocklist, durationSeconds: durationSeconds, isLocked: isLocked,
                                        isLocalOnly: viewModel.isSyncOn && isLocalOnly)
        }
        dismiss()
    }
}

#Preview {
    let viewModel = WillpowerViewModel()
    let blocklist = BlocklistConfig(
        name: "Social Media",
        domains: ["twitter.com", "facebook.com", "instagram.com"]
    )
    viewModel.blocklists.append(blocklist)

    return ActivationSheet(
        viewModel: viewModel,
        listId: blocklist.id,
        mode: .block
    )
}
