import FamilyControls
import SwiftUI
import WillpowerKit

struct ListsView: View {
    let model: PhoneModel
    @State var path: [UUID] = []
    /// The list just made from a template that needs a pick in Apple's app picker.
    @State private var hint: (list: UUID, text: String)?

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
            .navigationDestination(for: UUID.self) { id in
                ListEditorView(model: model, listId: id, pickerHint: hint?.list == id ? hint?.text : nil)
            }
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
        Button("New Blocklist", systemImage: "shield") { path = [model.addBlocklist()] }
        Button("New Allowlist", systemImage: "checkmark.shield") { path = [model.addList(name: "New Allowlist", mode: .allow)] }
        Section("Templates") {
            ForEach(ListMode.forMode(.block).presets) { preset in
                Button(preset.name, systemImage: preset.icon) {
                    let id = model.addList(name: preset.name, mode: .block, preset: preset)
                    hint = preset.pickerHint.map { (id, $0) }
                    path = [id]
                }
            }
        }
    }
}

struct ListEditorView: View {
    let model: PhoneModel
    let listId: UUID
    /// Opens the app picker once with this text. Apple lets only the user pick a category.
    var pickerHint: String?

    @Environment(\.dismiss) private var dismiss
    @State private var hasShownHint = false
    @State private var name = ""
    @State private var newDomain = ""
    @State private var domainError: String?
    @State private var isPickingApps = false
    @State private var picked = FamilyActivitySelection()
    @State private var editedSchedule: ScheduleDraft?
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
        .onAppear {
            name = list?.name ?? ""
            if pickerHint != nil, !hasShownHint, model.isAuthorized { pickApps() }
            hasShownHint = true
        }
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
                if block != nil {
                    Label(list.mode == .block
                          ? "This list is running. You can add to it, but you can't remove anything."
                          : "This list is running. Websites you remove are blocked right away.", systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                } else if model.hasContent(list) {
                    Button("Start Block", systemImage: "play.fill") { isStarting = true }
                }
            }

            pendingRows

            if list.mode == .block { appSection }
            websiteSection(list)
            if list.mode == .allow {
                StrictModeSection(isStrict: Binding(
                    get: { list.isStrict },
                    set: { value in model.change(listId) { $0.isStrict = value } }
                ), block: block, commitmentDelay: model.state.commitmentDelay)
            }

            Section {
                ForEach(list.triggers.filter { $0.type == .scheduleBased }) { trigger in
                    Button { editedSchedule = ScheduleDraft(trigger) } label: {
                        Label(trigger.summary, systemImage: "calendar.badge.clock")
                            .foregroundStyle(trigger.isEnabled ? .primary : .secondary)
                    }
                }
                Button("Add Schedule", systemImage: "plus") { editedSchedule = ScheduleDraft() }
            } header: {
                Text("Schedules")
            }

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
                Button("Delete List", role: .destructive) { isConfirmingDelete = true }
                    .disabled(block?.isLocked == true)
            }
        }
        .navigationTitle(list.name)
        .familyActivityPicker(headerText: pickerHint, isPresented: $isPickingApps, selection: $picked)
        .onChange(of: isPickingApps) { _, isOpen in
            if !isOpen { model.setSelection(AppSelection(picked), for: listId) }
        }
        .sheet(item: $editedSchedule) { draft in
            ScheduleEditorView(draft: draft) { saveSchedule($0) } onDelete: { deleteSchedule(draft.id) }
        }
        .sheet(isPresented: $isStarting) { StartBlockView(model: model, list: list) }
        .confirmationDialog("Delete \(list.name)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete List", role: .destructive) {
                model.deleteList(listId)
                dismiss()
            }
        } message: {
            if model.isSyncOn { Text("It is deleted on your other devices too.") }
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
                    PendingChangeRow(title: "Apps you removed", appliesAt: apps.appliesAt) { model.undoSelection(for: listId) }
                }
            } footer: {
                Text("Until then, this list blocks everything it did before.")
            }
        }
    }

    private var appSection: some View {
        let selection = model.selection(for: listId)
        return Section {
            ForEach(Array(selection.categories), id: \.self) { Label($0) }
            ForEach(Array(selection.apps), id: \.self) { Label($0) }
            ForEach(Array(selection.websites), id: \.self) { Label($0) }
            Button(selection.isEmpty ? "Choose Apps" : "Change Apps", systemImage: "square.grid.2x2", action: pickApps)
        } header: {
            Text("Apps on This Device")
        }
    }

    private func pickApps() {
        picked = model.selection(for: listId).picked
        isPickingApps = true
    }

    private func websiteSection(_ list: BlocklistConfig) -> some View {
        let skipped = list.mode == .block
            ? SiteCatalog.screenTimeDomains(blocking: Set(list.domains)).skipped
            : max(0, list.domains.count - SiteCatalog.screenTimeLimit)
        return Section {
            ForEach(list.domains, id: \.self) { domain in
                VStack(alignment: .leading, spacing: 2) {
                    Text(domain)
                    if list.mode == .allow, let block, !block.domains.contains(domain) {
                        Text("Allowed after this block ends")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                    .deleteDisabled(list.mode == .block && block?.domains.contains(domain) == true)
            }
            .onDelete { offsets in model.change(listId) { $0.domains.remove(atOffsets: offsets) } }

            HStack {
                TextField("Add website", text: $newDomain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onSubmit { addDomains(to: list) }
                Button("Add", systemImage: "plus.circle.fill") { addDomains(to: list) }
                    .labelStyle(.iconOnly)
                    .disabled(newDomain.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let domainError {
                Text(domainError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if list.mode == .block {
                Toggle("Block adult websites", isOn: Binding(
                    get: { list.blocksAdultContent },
                    set: { value in model.change(listId) { $0.blocksAdultContent = value } }
                ))
                .disabled(block?.blocksAdultContent == true)
            }
        } header: {
            Text(list.mode == .block ? "Blocked Websites" : "Allowed Websites")
        } footer: {
            if skipped > 0 {
                Text("iOS can filter \(SiteCatalog.screenTimeLimit) websites at a time. \(skipped) of these are not \(list.mode == .block ? "blocked" : "allowed") on this device.")
                    .foregroundStyle(.orange)
            } else if list.mode == .allow {
                Text("Every other website is blocked. Apps stay open.")
            }
        }
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { name = list?.name ?? "" } else { model.change(listId) { $0.name = trimmed } }
    }

    private func addDomains(to list: BlocklistConfig) {
        let result = DomainParser.paste(newDomain, existing: list.domains, exampleDomain: ListMode.forMode(list.mode).domainExample)
        newDomain = result.remainingInput
        domainError = result.error
        if !result.newDomains.isEmpty { model.change(listId) { $0.domains += result.newDomains } }
    }

    private func saveSchedule(_ draft: ScheduleDraft) {
        model.change(listId) { list in
            if let index = list.triggers.firstIndex(where: { $0.id == draft.id }) {
                list.triggers[index] = draft.trigger
            } else {
                list.triggers.append(draft.trigger)
            }
        }
    }

    private func deleteSchedule(_ id: UUID) {
        model.change(listId) { $0.triggers.removeAll { $0.id == id } }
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
