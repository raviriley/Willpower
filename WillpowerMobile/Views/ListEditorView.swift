import FamilyControls
import SwiftUI
import WillpowerKit

/// A saved list. Every edit counts at once, or waits when Commitment says so.
struct ListEditorView: View {
    let model: PhoneModel
    let listId: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isConfirmingDelete = false

    private var list: BlocklistConfig? { model.list(listId) }
    private var block: ActiveBlock? { model.block(for: listId) }

    var body: some View {
        Group {
            if let list {
                form(list)
            } else {
                ContentUnavailableView("List Not Found", systemImage: "list.bullet.rectangle")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = list?.name ?? "" }
        .onChange(of: list?.name) { _, newName in
            if let newName, newName != name.trimmingCharacters(in: .whitespaces) { name = newName }
        }
        .onDisappear(perform: saveName)
    }

    private func form(_ list: BlocklistConfig) -> some View {
        Form {
            AccessWarning(model: model)

            Section {
                TextField("Name", text: $name)
                    .onSubmit(saveName)
                if let block {
                    Label(list.mode == .block
                          ? "This list is running. You can add to it, but nothing is unblocked until the block ends."
                          : "This list is running. Websites you remove are blocked right away.",
                          systemImage: block.isLocked ? "lock.fill" : "shield.fill")
                        .foregroundStyle(.secondary)
                }
            }

            pendingRows

            ListFields(list: list, selection: model.selection(for: listId), deviceApps: model.data.apps, block: block,
                       lockEnd: { model.state.lockEnd(saving: $0, in: list, now: model.now) },
                       webFilter: model.data.webFilter ?? [], commitmentDelay: model.state.commitmentDelay,
                       change: { model.change(listId, $0) }, select: { model.setSelection($0, for: listId) })

            if !list.apps.isEmpty || !list.keywords.isEmpty {
                Section {
                    if !list.apps.isEmpty {
                        LabeledContent("Mac apps", value: list.apps.map(\.name).formatted(.list(type: .and)))
                    }
                    if !list.keywords.isEmpty {
                        LabeledContent("Keywords", value: list.keywords.formatted(.list(type: .and)))
                    }
                } header: {
                    Text("Only on Your Mac")
                } footer: {
                    Text("Change these on your Mac.")
                }
            }

            Section {
                HoldToDeleteButton(title: "Delete List") { isConfirmingDelete = true }
                    .disabled(block?.isLocked == true)
            }
        }
        .navigationTitle(list.name)
        .sheet(isPresented: $isConfirmingDelete) {
            DeleteConfirmation(list: list, now: model.now) {
                model.deleteList(listId)
                dismiss()
            }
        }
    }

    @ViewBuilder private var pendingRows: some View {
        let change = model.pendingChange(forList: listId)
        let apps = model.data.apps.pending[listId]
        if change != nil || apps != nil {
            Section {
                if let change {
                    PendingChangeRow(title: "Your change to this list", appliesAt: change.appliesAt) { model.undo(change) }
                }
                if let apps {
                    PendingChangeRow(title: "Apps or websites you removed", appliesAt: apps.appliesAt) { model.undoSelection(for: listId) }
                }
            } footer: {
                Text("Until then, this list blocks everything it did before.")
            }
        }
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { name = list?.name ?? "" } else { model.change(listId) { $0.name = trimmed } }
    }
}
