import FamilyControls
import ManagedSettings
import SwiftUI
import WillpowerKit

/// The apps, websites, and schedules of a list, with the controls to edit them.
/// `change` and `select` decide what an edit does: save it, or keep it in a draft.
struct ListFields: View {
    let list: BlocklistConfig
    let selection: AppSelection
    /// Has the apps that come along with the websites of the list.
    let deviceApps: DeviceAppRules<AppSelection>
    var block: ActiveBlock?
    let commitmentDelay: Int
    /// Opens the app picker for this template when it is set, and clears it when the picker closes.
    @Binding var template: ListPreset?
    let change: ((inout BlocklistConfig) -> Void) -> Void
    let select: (AppSelection) -> Void

    @State private var isPickingApps = false
    @State private var picked = FamilyActivitySelection()
    @State private var hasLeftOutWebsites = false
    @State private var newDomain = ""
    @State private var domainError: String?
    @State private var editedSchedule: ScheduleDraft?

    var body: some View {
        if list.mode == .block { appSection }
        websiteSection
        if list.mode == .allow {
            StrictModeSection(isStrict: Binding(get: { list.isStrict }, set: { value in change { $0.isStrict = value } }),
                              block: block, commitmentDelay: commitmentDelay)
        }
        scheduleSection
    }

    private var appSection: some View {
        Section {
            AppRows(selection: selection)
            AppRows(selection: deviceApps.desiredApps(blockedWith: list.domains).subtracting(selection), note: "Blocked with its website")
            Button(selection.hasApps ? "Change Apps" : "Choose Apps", systemImage: "square.grid.2x2") {
                Haptic.tap.play()
                pickApps()
            }
                .familyActivityPicker(headerText: pickerHeader, isPresented: $isPickingApps, selection: $picked)
                .onChange(of: isPickingApps) { _, isOpen in
                    guard !isOpen else { return }
                    selectPickedApps()
                    template = nil
                }
                .alert("Add Websites by Name", isPresented: $hasLeftOutWebsites) {
                    Button("OK") { Haptic.tap.play() }
                } message: {
                    Text("iOS hides the names of websites you pick here, so Willpower can't sync them. Add them under Blocked Websites instead.")
                }
                .onChange(of: template?.id) { _, id in
                    if id != nil { pickApps() }
                }
        } header: {
            Text("Apps on This Device")
        } footer: {
            // iOS does not tell which apps were picked, so this cannot check whether YouTube is one of them.
            if list.domains.contains(where: SiteCatalog.isYouTube), deviceApps.desired(forSite: "youtube.com").isEmpty {
                Text("This list blocks YouTube in browsers. To block the YouTube app, choose it here.")
            }
        }
    }

    /// Apple's picker also offers websites, and nothing hides them. Added by name, a website is blocked on the user's other
    /// devices too. The names of picked ones stay hidden.
    private var pickerHeader: String {
        "\(template?.pickerHint ?? "Choose only apps here, not websites.") To block a website, add it under Blocked Websites."
    }

    private func pickApps() {
        picked = selection.picked
        isPickingApps = true
    }

    /// Leaves out new websites. The ones a list already has stay until the user removes them, so no list gets weaker by itself.
    private func selectPickedApps() {
        var chosen = AppSelection(picked)
        let newWebsites = chosen.websites.subtracting(selection.websites)
        chosen.websites.subtract(newWebsites)
        select(chosen)
        hasLeftOutWebsites = !newWebsites.isEmpty
    }

    private var websiteSection: some View {
        let pickedWebsites = selection.websites.inStableOrder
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
            .onDelete { offsets in change { $0.domains.remove(atOffsets: offsets) } }
            ForEach(pickedWebsites, id: \.self) { PickedWebsiteRow(website: $0).deleteDisabled(block != nil) }
                .onDelete { offsets in
                    var remaining = selection
                    remaining.websites.subtract(offsets.map { pickedWebsites[$0] })
                    select(remaining)
                }

            HStack {
                TextField("Add website", text: $newDomain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onSubmit(addDomains)
                Button("Add", systemImage: "plus.circle.fill", action: addDomains)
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
                    set: { value in change { $0.blocksAdultContent = value } }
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

    private var scheduleSection: some View {
        Section("Schedules") {
            ForEach(list.triggers.filter { $0.type == .scheduleBased }) { trigger in
                Button { edit(ScheduleDraft(trigger)) } label: {
                    Label(trigger.summary, systemImage: "calendar.badge.clock")
                        .foregroundStyle(trigger.isEnabled ? .primary : .secondary)
                }
            }
            Button("Add Schedule", systemImage: "plus") { edit(ScheduleDraft()) }
                .sheet(item: $editedSchedule) { draft in
                    ScheduleEditorView(draft: draft) { saveSchedule($0) } onDelete: {
                        change { $0.triggers.removeAll { $0.id == draft.id } }
                    }
                }
        }
    }

    private func addDomains() {
        let result = DomainParser.paste(newDomain, existing: list.domains, exampleDomain: ListMode.forMode(list.mode).domainExample)
        newDomain = result.remainingInput
        domainError = result.error
        (result.error == nil ? Haptic.tap : .error).play()
        if !result.newDomains.isEmpty { change { $0.domains += result.newDomains } }
    }

    private func edit(_ schedule: ScheduleDraft) {
        Haptic.tap.play()
        editedSchedule = schedule
    }

    private func saveSchedule(_ draft: ScheduleDraft) {
        change { list in
            if let index = list.triggers.firstIndex(where: { $0.id == draft.id }) {
                list.triggers[index] = draft.trigger
            } else {
                list.triggers.append(draft.trigger)
            }
        }
    }
}

private extension ListPreset {
    var pickerHint: String? {
        switch apps {
        case .named([]): nil
        case .named(let names): "Choose the apps you have: \(names.formatted(.list(type: .and)))."
        case .everyGame: "Choose Games to block every game on this device."
        }
    }
}

/// Only iOS knows the names behind the tokens, so it draws these labels.
struct AppRows: View {
    let selection: AppSelection
    var note: String?

    var body: some View {
        // The app loads the selection again every few seconds, so its own order would move the rows each time.
        ForEach(selection.categories.inStableOrder, id: \.self) { token in row { Label(token) } }
        ForEach(selection.apps.inStableOrder, id: \.self) { token in row { Label(token) } }
    }

    @ViewBuilder private func row(@ViewBuilder _ label: @escaping () -> some View) -> some View {
        if let note {
            SteadyLabel(label: label).labelStyle(NotedLabelStyle(note: note))
        } else {
            SteadyLabel(label: label)
        }
    }
}

/// Puts a note under the title of a label.
private struct NotedLabelStyle: LabelStyle {
    let note: String

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 16) {
            configuration.icon
            VStack(alignment: .leading, spacing: 2) {
                configuration.title
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A website from Apple's picker, saved by an earlier version.
struct PickedWebsiteRow: View {
    let website: WebDomainToken

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SteadyLabel { Label(website).labelStyle(.titleOnly) }
            Text("Only on this device")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
