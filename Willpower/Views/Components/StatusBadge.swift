import SwiftUI
import WillpowerKit

extension ActiveBlock {
    /// Every status uses the same colors: green is active, orange is a warning, red is blocked or locked, and gray is inactive.
    var statusColor: Color { isLocked ? .red : .green }
}

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2)
            .fontWeight(.semibold)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

extension StatusBadge {
    init(block: ActiveBlock) {
        self.init(text: block.isLocked ? "LOCKED" : "ACTIVE", color: block.statusColor)
    }
}

#Preview {
    VStack(spacing: 10) {
        StatusBadge(text: "LOCKED", color: .red)
        StatusBadge(text: "ACTIVE", color: .green)
        StatusBadge(text: "EXPIRED", color: .gray)
    }
    .padding()
}
