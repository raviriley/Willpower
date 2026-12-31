import SwiftUI
import WillpowerKit

struct StatusDashboardView: View {
    var viewModel: WillpowerViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(viewModel.otherDevices.filter { !$0.isProtected }) { device in
                    Label("Blocking is off on \(device.name)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                StatCard(
                    title: "Active Blocks",
                    value: "\(ActiveBlock.grouped(viewModel.liveBlocks).count)",
                    icon: "shield.fill",
                    color: viewModel.liveBlocks.isEmpty ? .gray : .red
                )
                StatCard(
                    title: "Websites Blocked",
                    value: "\(viewModel.totalDomainsBlocked)",
                    icon: "globe",
                    color: viewModel.totalDomainsBlocked == 0 ? .gray : .orange
                )
                if viewModel.totalAppsBlocked > 0 {
                    StatCard(
                        title: "Apps Blocked",
                        value: "\(viewModel.totalAppsBlocked)",
                        icon: "app.badge.fill",
                        color: .orange
                    )
                }
                StatCard(
                    title: "Blocklists",
                    value: "\(viewModel.regularBlocklists.count)",
                    icon: "list.bullet",
                    color: .accentColor
                )
                if viewModel.hasActiveAllowList {
                    StatCard(
                        title: "Allowlist Active",
                        value: "\(viewModel.totalDomainsAllowed) allowed",
                        icon: "checkmark.shield.fill",
                        color: .green
                    )
                }
            }
            .padding()
        }
        .navigationTitle("Status")
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Spacer()
            }

            Text(value)
                .font(.system(size: 32, weight: .bold, design: .rounded))

            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

#Preview {
    StatusDashboardView(viewModel: WillpowerViewModel())
}
