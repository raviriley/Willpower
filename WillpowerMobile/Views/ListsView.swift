import FamilyControls
import SwiftUI
import WillpowerKit

/// A list the user is still setting up. Nothing is saved until they confirm the review.
struct NewList: Identifiable {
    var list: BlocklistConfig
    /// Opens the app picker once with this text.
    var pickerHint: String?
    var id: UUID { list.id }

    static var distractingApps: Self { Self(list: BlocklistConfig(name: "Distracting Apps", domains: [])) }
}

struct ListsView: View {
    let model: PhoneModel
    @State var draft: NewList?
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach([BlocklistMode.block, .allow], id: \.self) { mode in
                    let lists = model.lists.filter { $0.mode == mode }
                    if !lists.isEmpty {
                        Section(mode == .block ? "Blocklists" : "Allowlists") {
                            ForEach(lists) { row($0) }
                        }
                    }
                }
            }
            .navigationTitle("Lists")
            .navigationDestination(for: UUID.self) { ListEditorView(model: model, listId: $0) }
            .toolbar {
                Menu("New List", systemImage: "plus") { newListButtons }
            }
            .overlay {
                if model.lists.isEmpty {
                    ContentUnavailableView {
                        Label("No Lists", systemImage: "list.bullet.rectangle")
                    } description: {
                        Text("A list groups the apps and websites you want to block together.")
                    } actions: {
                        Menu("Create List") { newListButtons }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .sheet(item: $draft) { draft in
            NewListView(model: model, pickerHint: draft.pickerHint, onCreate: { path = [$0] }, list: draft.list)
        }
    }

    private func row(_ list: BlocklistConfig) -> some View {
        NavigationLink(value: list.id) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(list.name)
                    Text(phoneContent(of: list, selection: model.selection(for: list.id)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let block = model.block(for: list.id) {
                    Image(systemName: block.isLocked ? "lock.fill" : "shield.fill")
                        .foregroundStyle(block.isLocked ? .red : .orange)
                        .accessibilityLabel(block.isLocked ? "Locked" : "Active")
                }
            }
        }
    }

    @ViewBuilder private var newListButtons: some View {
        Button("New Blocklist", systemImage: "shield") { draft = .distractingApps }
        if model.settings.allowlistsEnabled {
            Button("New Allowlist", systemImage: "checkmark.shield") {
                draft = NewList(list: BlocklistConfig(name: "New Allowlist", domains: [], mode: .allow))
            }
        }
        Section("Templates") {
            ForEach(ListMode.forMode(.block).presets) { preset in
                Button(preset.name, systemImage: preset.icon) {
                    draft = NewList(list: BlocklistConfig(name: preset.name, domains: preset.domains), pickerHint: preset.pickerHint)
                }
            }
        }
    }
}

/// A saved list. Every edit counts at once, or waits when Commitment says so.
struct ListEditorView: View {
    let model: PhoneModel
    let listId: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isConfirmingDelete = false
    @State private var isStarting = false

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
                } else if model.hasContent(list) {
                    Button("Start Block", systemImage: "play.fill") { isStarting = true }
                }
            }

            pendingRows

            ListFields(list: list, selection: model.selection(for: listId), block: block, commitmentDelay: model.state.commitmentDelay,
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
        .sheet(isPresented: $isStarting) { StartBlockView(model: model, list: list) }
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

/// A schedule being edited, saved only when the user is done.
struct ScheduleDraft: Identifiable {
    let id: UUID
    let isNew: Bool
    var isEnabled = true
    var window = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 17, endMinute: 0,
                                                     weekdays: ScheduleBasedTrigger.ScheduleWindow.weekdaysOnly)
    /// Lists made on a Mac can hold more than one window. The editor changes the first.
    private var otherWindows: [ScheduleBasedTrigger.ScheduleWindow] = []

    init() {
        id = UUID()
        isNew = true
    }

    init(_ trigger: TriggerConfig) {
        id = trigger.id
        isNew = false
        isEnabled = trigger.isEnabled
        let windows = trigger.scheduleBased?.windows ?? []
        if let first = windows.first { window = first }
        otherWindows = Array(windows.dropFirst())
    }

    var trigger: TriggerConfig {
        TriggerConfig(id: id, type: .scheduleBased, scheduleBased: ScheduleBasedTrigger(windows: [window] + otherWindows), isEnabled: isEnabled)
    }

    var isValid: Bool {
        !window.weekdays.isEmpty && (window.startHour, window.startMinute) != (window.endHour, window.endMinute)
    }
}

struct ScheduleEditorView: View {
    @State var draft: ScheduleDraft
    let onSave: (ScheduleDraft) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var isOvernight: Bool {
        (draft.window.startHour, draft.window.startMinute) > (draft.window.endHour, draft.window.endMinute)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Starts", selection: time(\.startHour, \.startMinute), displayedComponents: .hourAndMinute)
                    DatePicker("Ends", selection: time(\.endHour, \.endMinute), displayedComponents: .hourAndMinute)
                } footer: {
                    if isOvernight { Text("Ends the next day.") }
                }
                Section("Days") {
                    WeekdayPicker(selectedDays: $draft.window.weekdays)
                        .frame(maxWidth: .infinity)
                }
                Section { Toggle("Schedule On", isOn: $draft.isEnabled) }
                if !draft.isNew {
                    Button("Delete Schedule", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .navigationTitle(draft.isNew ? "New Schedule" : "Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(!draft.isValid)
                }
            }
        }
    }

    private func time(_ hour: WritableKeyPath<ScheduleBasedTrigger.ScheduleWindow, Int>,
                      _ minute: WritableKeyPath<ScheduleBasedTrigger.ScheduleWindow, Int>) -> Binding<Date> {
        // A fixed day, so a daylight saving change today cannot shift the hour.
        Binding(
            get: {
                Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: draft.window[keyPath: hour], minute: draft.window[keyPath: minute])) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                draft.window[keyPath: hour] = parts.hour ?? 0
                draft.window[keyPath: minute] = parts.minute ?? 0
            }
        )
    }
}
