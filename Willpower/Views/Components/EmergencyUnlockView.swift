import SwiftUI
import WillpowerKit

/// What the unlock view needs from the Mac's or the iPhone's model.
@MainActor
protocol EmergencyUnlocking {
    var now: Date { get }
    var clockOffset: TimeInterval { get }
    var isEmergencyUnlockEnabled: Bool { get }
    /// The wait in force, in seconds.
    var emergencyUnlockWait: Int { get }
    var isSyncOn: Bool { get }
    var emergencyAvailability: EmergencyUnlock.Availability { get }
    var emergencyRequest: EmergencyRequest? { get }

    func requestEmergencyUnlock(of block: ActiveBlock)
    func confirmEmergencyUnlock(of block: ActiveBlock)
    func cancelEmergencyUnlock()
}

/// Shown below the switch in Settings on both platforms.
func emergencyUnlockNote(wait: Int, isSyncOn: Bool) -> String {
    let delay = wait == 0 ? "without a wait" : "after you wait \(waitDescription(wait))"
    return "Emergency Unlock lets you end one locked block a week\(isSyncOn ? " on all your devices" : ""), \(delay). If you turn it on or shorten the wait during a locked block, the change takes effect when that block ends."
}

/// Shown before a locked block starts, while there is still time to turn the exit on.
func lockNote(hasEmergencyUnlock: Bool) -> String {
    hasEmergencyUnlock
        ? "You can't end it early, except with an emergency unlock."
        : "You can't end it early. To be able to end one block a week, turn on Emergency Unlock in Settings first."
}

/// The slow way out of a locked block: ask, wait, then confirm within a few minutes.
struct EmergencyUnlockView: View {
    let viewModel: any EmergencyUnlocking
    let block: ActiveBlock
    /// Says which block this ends when one card shows several.
    var name: String?

    @State private var isConfirmingRequest = false

    private var request: EmergencyRequest? {
        viewModel.emergencyRequest.flatMap { $0.blockId == block.id ? $0 : nil }
    }

    private var wait: Int { viewModel.emergencyUnlockWait }

    /// Waiting gains nothing on a block that ends first.
    private var endsBeforeUnlock: Bool {
        block.expiresAt.map { $0 <= viewModel.now.addingTimeInterval(TimeInterval(wait)) } ?? false
    }

    private var scope: String { name.map { " for \($0)" } ?? "" }

    private var isShared: Bool { viewModel.isSyncOn && !block.isLocalOnly }

    var body: some View {
        if let request {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = context.date.addingTimeInterval(viewModel.clockOffset)
                if now < request.opensAt {
                    waiting(until: request.opensAt)
                } else if now < request.closesAt {
                    open(until: request.closesAt)
                }
            }
        } else if block.isLocked && viewModel.isEmergencyUnlockEnabled && !endsBeforeUnlock {
            idle
        }
    }

    @ViewBuilder private var idle: some View {
        switch viewModel.emergencyAvailability {
        case .turnedOff:
            EmptyView()
        case .usedUntil(let date):
            Text("Emergency unlock used. The next one is available \(formattedEnd(date)).")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .available:
            Button("Emergency Unlock\(scope)…") {
                Haptic.tap.play()
                isConfirmingRequest = true
            }
                #if os(macOS)
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .font(.callout)
                #endif
                .confirmationDialog(wait == 0 ? "End this block\(scope)?" : "Ask for an emergency unlock\(scope)?", isPresented: $isConfirmingRequest) {
                    Button(wait == 0 ? "End Block" : "Start the Wait", role: wait == 0 ? .destructive : nil) {
                        Haptic.tap.play()
                        viewModel.requestEmergencyUnlock(of: block)
                        // Without a wait the request opens at once, and this dialog was the question to confirm.
                        if wait == 0 { viewModel.confirmEmergencyUnlock(of: block) }
                    }
                    Button("Keep Blocking", role: .cancel) { Haptic.tap.play() }
                } message: {
                    let devices = isShared ? " on all your devices" : ""
                    Text(wait == 0
                         ? "The block ends right away\(devices). You can end one block a week this way."
                         : "The block stays on while you wait. After \(waitDescription(wait)) you have 10 minutes to end it\(devices). You can end one block a week this way.")
                }
        }
    }

    private func waiting(until date: Date) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "hourglass")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text("Emergency unlock opens in")
                    TimeRemainingView(expiresAt: date, showsEnd: false)
                }
                Text("The block\(name.map { " of \($0)" } ?? "") stays on until then.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Keep Blocking", action: keepBlocking)
                .ignoresTapsOnRow()
        }
    }

    private func open(until date: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("You can end this block for the next")
                TimeRemainingView(expiresAt: date, showsEnd: false)
            }
            HStack {
                Button("Keep Blocking", action: keepBlocking)
                    .buttonStyle(.borderedProminent)
                Button("End Block", role: .destructive) {
                    Haptic.tap.play()
                    viewModel.confirmEmergencyUnlock(of: block)
                }
                .ignoresTapsOnRow()
            }
            Text("Ending \(name.map { "the block of \($0)" } ?? "it") uses your unlock for this week\(viewModel.isSyncOn ? " on every device" : "").")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func keepBlocking() {
        Haptic.tap.play()
        viewModel.cancelEmergencyUnlock()
    }
}
