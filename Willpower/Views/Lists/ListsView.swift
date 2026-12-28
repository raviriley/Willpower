import SwiftUI
import WillpowerKit

struct ListsView: View {
    @Bindable var viewModel: WillpowerViewModel
    let mode: BlocklistMode
    private var style: ListMode { .forMode(mode) }
    private var lists: [BlocklistConfig] {
        mode == .block ? viewModel.regularBlocklists : viewModel.allowLists
    }
    private var deletions: [PendingChange] { viewModel.pendingDeletions(of: mode) }
    private var canCreate: Bool { mode == .block || viewModel.allowlistsEnabled }
    private var selection: Binding<UUID?> {
        Binding(
            get: { viewModel.selectedListId(for: mode) },
            set: { viewModel.selectList($0, mode: mode) }
        )
    }

    var body: some View {
        List(selection: selection) {
            ForEach(lists) { list in
                ListRowView(list: list, isActive: viewModel.isBlocklistActive(list), isLocked: viewModel.isBlocklistLocked(list))
                    .tag(list.id)
                    .contextMenu {
                        Button("Activate...") {
                            selection.wrappedValue = list.id
                            viewModel.activationTarget = ActivationTarget(listId: list.id, mode: mode)
                        }
                        .disabled(viewModel.isBlocklistActive(list) || !list.hasContent)
                        Button("Extend...") {
                            selection.wrappedValue = list.id
                            viewModel.activationTarget = ActivationTarget(listId: list.id, mode: mode)
                        }
                        .disabled(viewModel.activeBlock(for: list)?.expiresAt == nil)
                    }
            }
            ForEach(deletions) { change in
                PendingChangeRow(title: change.title(in: viewModel.daemonState), change: change) { viewModel.undo(change) }
                    .selectionDisabled()
            }
        }
        .listStyle(.inset)
        .navigationTitle(style.listsTitle)
        .toolbar {
            if canCreate {
                ToolbarItem {
                    Button { viewModel.startNewList(mode: mode) } label: {
                        Label(style.newLabel, systemImage: "plus")
                    }
                }
            }
        }
        .overlay {
            if lists.isEmpty && deletions.isEmpty {
                ContentUnavailableView {
                    Label(style.emptyTitle, systemImage: mode == .block ? "list.bullet.rectangle" : "checkmark.shield")
                } description: {
                    Text(canCreate ? style.emptyDescription : "To create an allowlist, turn on Allowlists in Settings.")
                } actions: {
                    if canCreate {
                        Button(style.emptyAction) { viewModel.startNewList(mode: mode) }
                            .buttonStyle(.borderedProminent)
                            .tint(style.tint)
                    }
                }
            }
        }
    }
}
