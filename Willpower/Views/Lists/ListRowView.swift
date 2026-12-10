import SwiftUI
import WillpowerKit

struct ListRowView: View {
    let list: BlocklistConfig
    let isActive: Bool
    let isLocked: Bool

    var body: some View {
        let style = ListMode.forMode(list.mode)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(list.name)
                    .font(.headline)
                Text("\(list.domains.count) domain\(list.domains.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isActive {
                Circle()
                    .fill(isLocked ? style.lockedTint : style.activeTint)
                    .frame(width: 10, height: 10)
                    .help(isLocked ? "Locked - cannot be deactivated" : "Active")
            }
        }
        .contentShape(Rectangle())
    }
}
