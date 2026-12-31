import SwiftUI
import WillpowerKit

struct ListRowView: View {
    let list: BlocklistConfig
    let activeBlock: ActiveBlock?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(list.name)
                    .font(.headline)
                Text(list.hasContent ? list.contentSummary : "Empty")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let activeBlock {
                Circle()
                    .fill(activeBlock.statusColor)
                    .frame(width: 10, height: 10)
                    .help(activeBlock.isLocked ? "Locked until its time is up" : "Active")
            }
        }
        .contentShape(Rectangle())
    }
}
