import SwiftUI
import WillpowerKit

struct ActiveBlocksDetailView: View {
    var viewModel: WillpowerViewModel

    private var groupedTriggerBlocks: [(trigger: IndependentTrigger, blocks: [ActiveBlock])] {
        var result: [(trigger: IndependentTrigger, blocks: [ActiveBlock])] = []

        for trigger in viewModel.independentTriggers {
            let matchingBlocks = viewModel.activeBlocks(for: trigger)
            if !matchingBlocks.isEmpty {
                result.append((trigger: trigger, blocks: matchingBlocks))
            }
        }
        return result
    }

    private var blocklistBlocks: [ActiveBlock] {
        let groupedIds = Set(groupedTriggerBlocks.flatMap { $0.blocks.map(\.id) })
        return viewModel.liveBlocks.filter { !groupedIds.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(groupedTriggerBlocks, id: \.trigger.id) { group in
                    ForEach(ActiveBlock.grouped(group.blocks), id: \.[0].id) { blocks in
                        ActiveBlockCard(viewModel: viewModel, title: group.trigger.name, reason: .visitCountTrigger, blocks: blocks)
                    }
                }

                ForEach(ActiveBlock.grouped(blocklistBlocks), id: \.[0].id) { blocks in
                    ActiveBlockCard(viewModel: viewModel, title: viewModel.name(of: blocks[0]), reason: blocks[0].reason, blocks: blocks)
                }
            }
            .padding()
        }
    }
}

struct ActiveBlockCard: View {
    let viewModel: WillpowerViewModel
    let title: String
    let reason: ActiveBlock.BlockReason
    /// A group from `ActiveBlock.grouped`, so the mode, end, and lock of the first one count for all.
    let blocks: [ActiveBlock]

    private var block: ActiveBlock { blocks[0] }
    private var domains: [String] { distinct(blocks.flatMap { isAllowList ? viewModel.openSites(of: $0) : $0.domains }, by: \.self) }
    private var apps: [BlockedApp] { distinct(blocks.flatMap(\.apps), by: \.id) }
    private var keywords: [String] { distinct(blocks.flatMap(\.keywords), by: \.self) }
    private var blocksAdultContent: Bool { blocks.contains(where: \.blocksAdultContent) }
    private var expiresAt: Date? { block.expiresAt }
    private var isLocked: Bool { block.isLocked }
    private var isAllowList: Bool { block.mode == .allow }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.headline)
                    if isAllowList {
                        StatusBadge(text: "ALLOWLIST", color: .green)
                    } else {
                        ReasonBadge(reason: reason)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    if let expiresAt {
                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TimeRemainingView(expiresAt: expiresAt)
                        }
                    } else {
                        Text("Indefinite")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    StatusBadge(
                        text: isLocked ? "LOCKED" : "ACTIVE",
                        color: isLocked ? .red : (isAllowList ? .green : .orange)
                    )
                }
            }

            Divider()
                .padding(.vertical, 10)

            if isAllowList {
                Text("\(domains.count) website\(domains.count == 1 ? "" : "s") allowed")
                    .font(.callout)
                    .foregroundStyle(.green)
                    .padding(.bottom, 4)
            }
            DomainsListView(domains: domains)
            if !apps.isEmpty || !keywords.isEmpty || blocksAdultContent {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(apps) { app in
                        HStack(spacing: 6) {
                            AppIcon(bundleIdentifier: app.bundleIdentifier, size: 14)
                            Text(app.name)
                        }
                    }
                    if !keywords.isEmpty {
                        DomainRow(domain: "Pages about \(keywords.formatted(.list(type: .or)))", icon: "text.magnifyingglass")
                    }
                    if blocksAdultContent {
                        DomainRow(domain: "Adult websites", icon: "eye.slash")
                    }
                }
                .font(.callout)
                .foregroundStyle(.primary.opacity(0.8))
                .padding(.top, domains.isEmpty ? 0 : 6)
            }
            if isLocked {
                // An unlock ends one block, so each needs its own. When none is left, one note is enough.
                ForEach(viewModel.emergencyAvailability == .available ? blocks : [block]) { block in
                    EmergencyUnlockView(viewModel: viewModel, block: block, name: blocks.count > 1 ? name(of: block) : nil)
                        .padding(.top, 12)
                }
            }
        }
        .padding()
        .background {
            if isAllowList {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.green.opacity(0.05))
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.background.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isAllowList ? Color.green.opacity(0.3) : .clear, lineWidth: 1)
        )
    }

    private func name(of block: ActiveBlock) -> String? {
        viewModel.blocklists.first { $0.id == block.blocklistId }?.name ?? block.domains.first
    }

    private func distinct<Item, Key: Hashable>(_ items: [Item], by key: (Item) -> Key) -> [Item] {
        var seen = Set<Key>()
        return items.filter { seen.insert(key($0)).inserted }
    }
}

struct DomainsListView: View {
    let domains: [String]

    private let columns = [
        GridItem(.flexible(), alignment: .leading),
        GridItem(.flexible(), alignment: .leading)
    ]

    var body: some View {
        if domains.count <= 4 {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(domains, id: \.self) { domain in
                    DomainRow(domain: domain)
                }
            }
        } else {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                ForEach(domains, id: \.self) { domain in
                    DomainRow(domain: domain)
                }
            }
        }
    }
}

struct DomainRow: View {
    let domain: String
    var icon = "globe"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(width: 14)
            Text(domain)
                .font(.callout)
                .foregroundStyle(.primary.opacity(0.8))
        }
    }
}

struct ReasonBadge: View {
    let reason: ActiveBlock.BlockReason

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: reason.iconName)
                .font(.caption)
            Text(reason.displayName)
                .font(.caption)
                .fontWeight(.medium)
        }
        .foregroundStyle(reason.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(reason.color.opacity(0.12))
        .clipShape(Capsule())
    }
}


#Preview {
    ActiveBlocksDetailView(viewModel: WillpowerViewModel())
}
