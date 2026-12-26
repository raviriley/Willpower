import SwiftUI
import WillpowerKit

/// Sets up a new list in two steps: fill it in, then review it. Only the checkmark saves it.
struct NewListView: View {
    let model: PhoneModel
    let pickerHint: String?
    let onCreate: (UUID) -> Void
    @State var list: BlocklistConfig

    @Environment(\.dismiss) private var dismiss
    @State private var selection = AppSelection()
    @State private var isReviewing = false
    @State private var isConfirmingDiscard = false

    private var hasContent: Bool { list.hasContent || !selection.isEmpty }
    private var name: String { list.name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            Form {
                AccessWarning(model: model)
                Section { TextField("Name", text: $list.name) }
                ListFields(list: list, selection: selection, commitmentDelay: model.state.commitmentDelay,
                           pickerHint: model.isAuthorized ? pickerHint : nil,
                           change: { $0(&list) }, select: { selection = $0 })
            }
            .navigationTitle(ListMode.forMode(list.mode).newLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasContent { isConfirmingDiscard = true } else { dismiss() } }
                        .confirmationDialog("Discard this list?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                            Button("Discard List", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Next") { isReviewing = true }
                        .disabled(!hasContent || name.isEmpty)
                }
            }
            .navigationDestination(isPresented: $isReviewing) { review }
        }
        .interactiveDismissDisabled(hasContent)
    }

    private var review: some View {
        Form {
            AccessWarning(model: model)
            ListReview(list: list, content: phoneContent(of: list, selection: selection), hasDeviceApps: selection.hasApps,
                       commitmentDelay: model.state.commitmentDelay, isSyncOn: model.isSyncOn, now: model.now)
            if selection.hasApps { Section("Apps") { AppRows(selection: selection) } }
            if !list.domains.isEmpty || !selection.websites.isEmpty {
                Section("Websites") {
                    ForEach(list.domains, id: \.self) { Text($0) }
                    ForEach(selection.websites.inStableOrder, id: \.self) { PickedWebsiteRow(website: $0) }
                }
            }
        }
        .navigationTitle("Review")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Create List", systemImage: "checkmark") {
                    list.name = name
                    model.create(list, selection: selection)
                    dismiss()
                    onCreate(list.id)
                }
            }
        }
    }
}
