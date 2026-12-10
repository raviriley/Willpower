import SwiftUI
import WillpowerKit

struct ListsView: View {
    @Bindable var viewModel: WillpowerViewModel
    let mode: BlocklistMode
    @State private var listToDelete: BlocklistConfig?
    @State private var isShowingDeleteConfirmation = false

    private var style: ListMode { .forMode(mode) }
    private var lists: [BlocklistConfig] {
        mode == .block ? viewModel.regularBlocklists : viewModel.allowLists
    }
    private var selection: Binding<UUID?> {
        Binding(
            get: { mode == .block ? viewModel.selectedBlocklistId : viewModel.selectedAllowlistId },
            set: { if mode == .block { viewModel.selectedBlocklistId = $0 } else { viewModel.selectedAllowlistId = $0 } }
        )
    }

    var body: some View {
        List(lists, selection: selection) { list in
            ListRowView(list: list, isActive: viewModel.isBlocklistActive(list), isLocked: viewModel.isBlocklistLocked(list))
                .tag(list.id)
                .contextMenu {
                    Button("Activate...") {
                        selection.wrappedValue = list.id
                        if mode == .block { viewModel.isShowingActivationSheet = true }
                        else { viewModel.isShowingAllowlistActivationSheet = true }
                    }
                    .disabled(viewModel.isBlocklistActive(list) || (!style.allowEmptyActivation && list.domains.isEmpty))
                    Divider()
                    Button("Delete", role: .destructive) {
                        listToDelete = list
                        isShowingDeleteConfirmation = true
                    }
                    .disabled(viewModel.isBlocklistLocked(list))
                }
        }
        .listStyle(.inset)
        .navigationTitle(style.listsTitle)
        .toolbar {
            ToolbarItem {
                Button(action: createNewList) {
                    Label(style.newLabel, systemImage: "plus")
                }
            }
        }
        .alert(style.deleteTitle, isPresented: $isShowingDeleteConfirmation, presenting: listToDelete) { list in
            Button("Cancel", role: .cancel) { listToDelete = nil }
            Button("Delete", role: .destructive) {
                viewModel.deleteBlocklist(list)
                listToDelete = nil
            }
        } message: { list in
            Text(style.deleteMessage(list))
        }
        .overlay {
            if lists.isEmpty {
                ContentUnavailableView {
                    Label(style.emptyTitle, systemImage: mode == .block ? "list.bullet.rectangle" : "checkmark.shield")
                } description: {
                    Text(style.emptyDescription)
                } actions: {
                    Button(style.emptyAction, action: createNewList)
                        .buttonStyle(.borderedProminent)
                        .tint(style.tint)
                }
            }
        }
    }

    private func createNewList() {
        if mode == .block { viewModel.createBlocklist(name: style.defaultName, domains: []) }
        else { viewModel.createAllowlist(name: style.defaultName, domains: []) }
    }
}
