import SwiftUI
import WillpowerKit

/// Says in plain words what a new list will do, before anything is saved.
struct ListReview: View {
    let list: BlocklistConfig
    /// What a blocklist blocks on this device, such as "3 apps and 7 websites".
    let content: String
    var hasDeviceApps = false
    let commitmentDelay: Int
    let isSyncOn: Bool
    let now: Date

    #if os(macOS)
    private let confirm = "click the checkmark"
    #else
    private let confirm = "tap the checkmark"
    #endif

    private var schedules: [TriggerConfig] { list.triggers.filter { $0.type == .scheduleBased && $0.isEnabled } }

    var body: some View {
        Section {
            if list.mode == .block {
                Label("\(list.name) blocks \(content).", systemImage: "shield")
            } else {
                Label("\(list.name) blocks every website except the \(list.domains.count == 1 ? "one" : "\(list.domains.count)") on it.", systemImage: "checkmark.shield")
                if list.isStrict {
                    Label("Strict Mode is on. Websites you add during a block stay blocked until it ends.", systemImage: "lock")
                }
            }
            ForEach(schedules) { schedule in
                ForEach(schedule.scheduleBased?.windows ?? []) { window in
                    Label("It starts by itself \(window.sentence). You can't end a scheduled block early.", systemImage: "calendar.badge.clock")
                }
            }
            if schedules.contains(where: { TriggerEvaluator().evaluateTrigger($0, visitRecords: [], now: now).isActive }) {
                Label("That includes now, so blocking starts when you \(confirm).", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else {
                Label(schedules.isEmpty ? "Nothing is blocked until you start it." : "You can also start it yourself at any time.", systemImage: "play")
            }
            if commitmentDelay > 0 {
                Label("Commitment is on. \(list.mode == .block ? "Removing something from" : "Adding a website to") this list later takes \(waitDescription(commitmentDelay)).", systemImage: "hourglass")
            }
            if isSyncOn {
                Label("Your other devices get this list too.\(hasDeviceApps ? " The apps you picked are blocked only on this device." : "")", systemImage: "icloud")
            }
        } footer: {
            Text("To save this list, \(confirm).")
        }
    }
}
