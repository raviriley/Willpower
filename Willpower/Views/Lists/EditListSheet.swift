import SwiftUI
import WillpowerKit

/// Edits a saved list. Its schedules have their own editor.
struct EditListSheet: View {
    let viewModel: WillpowerViewModel
    let deniedBrowsers: [String]

    @State private var draft: EditDraft<BlocklistConfig>
    @State private var entry = ListEntry()
    @State private var entryError: String?

    init(viewModel: WillpowerViewModel, list: BlocklistConfig, deniedBrowsers: [String]) {
        self.viewModel = viewModel
        self.deniedBrowsers = deniedBrowsers
        _draft = State(initialValue: EditDraft(list))
    }

    private var list: BlocklistConfig { draft.edited }
    private var style: ListMode { .forMode(list.mode) }
    private var name: String { list.name.trimmingCharacters(in: .whitespaces) }
    private var activeBlock: ActiveBlock? { viewModel.activeBlock(for: list) }

    /// What Save would keep now. It adds what is still typed, so the warnings must cover that too.
    private var listToSave: BlocklistConfig {
        var list = list
        var entry = entry
        _ = entry.add(to: &list)
        return list
    }

    private var notices: [EditorNotice] {
        var notices: [EditorNotice] = []
        if let entryError { notices.append(.error(entryError)) }
        let list = listToSave
        guard list != draft.original else { return notices }
        if let locked = viewModel.lockedEdit(saving: list) {
            let items = shortList(locked.items)
            let loss = list.mode == .block ? "unblock \(items)" : "add \(items) back"
            notices.append(.warning("This list is locked until \(formattedEnd(locked.end)). If you save, you can't \(loss) before then."))
        }
        if viewModel.commitmentDelay > 0 {
            notices.append(.commitment(commitmentNote(for: list.mode, delay: viewModel.commitmentDelay)))
        }
        return notices
    }

    var body: some View {
        EditorSheet(title: style.editLabel, hasChanges: draft.hasChanges || !entry.isEmpty, canSave: !name.isEmpty,
                    notices: notices, onSave: save) {
            Section("Name") {
                TextField(style.namePlaceholder, text: $draft.edited.name)
                    .textFieldStyle(.plain)
            }
            DomainsSection(list: $draft.edited, entry: $entry, activeBlock: activeBlock)
            if list.mode == .block {
                BlockedContentSections(list: $draft.edited, entry: $entry, activeBlock: activeBlock, deniedBrowsers: deniedBrowsers)
            } else {
                StrictModeSection(isStrict: $draft.edited.isStrict, block: activeBlock, commitmentDelay: viewModel.commitmentDelay)
            }
        }
        .onChange(of: entry.typed) { entryError = nil }
    }

    private func save() -> Bool {
        entryError = entry.add(to: &draft.edited)
        guard entryError == nil else { return false }
        draft.edited.name = name
        viewModel.saveList(draft)
        return true
    }
}

/// "a.com, b.com, and 4 more"
private func shortList(_ items: [String]) -> String {
    let shown = items.count > 4 ? items.prefix(3) + ["\(items.count - 3) more"] : items[...]
    return shown.formatted(.list(type: .and))
}
