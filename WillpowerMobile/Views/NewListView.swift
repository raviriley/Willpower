import SwiftUI
import WillpowerKit

/// Sets up a new list in two steps: fill it in, then review it. Only the checkmark saves it.
struct NewListView: View {
    let model: PhoneModel
    @State var list: BlocklistConfig

    @Environment(\.dismiss) private var dismiss
    @State private var selection = AppSelection()
    /// Apps chosen for the websites of a template, by `SiteApp.site`. Saved with the list.
    @State private var siteApps: [String: AppSelection] = [:]
    /// What the Gaming template added to `selection`.
    @State private var games = AppSelection()
    @State private var guide: AppGuideRequest?
    /// Every step of the guides so far. Home does not ask again for an app the user skipped here.
    @State private var askedSteps: [String] = []
    @State private var isReviewing = false
    @State private var isConfirmingDiscard = false
    @FocusState private var isNaming: Bool

    private var hasContent: Bool { list.hasContent || !selection.isEmpty }
    private var style: ListMode { ListMode.forMode(list.mode) }
    private var name: String { list.name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            Form {
                AccessWarning(model: model)
                Section {
                    TextField(style.namePlaceholder, text: $list.name)
                        .focused($isNaming)
                }
                if list.mode == .block { TemplateSection(list: $list, added: chooseApps, removed: removeApps) }
                ListFields(list: list, selection: selection, deviceApps: draftRules, commitmentDelay: model.state.commitmentDelay,
                           change: { $0(&list) }, select: { selection = $0 })
            }
            .navigationTitle(style.newLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Haptic.tap.play()
                        if hasContent { isConfirmingDiscard = true } else { dismiss() }
                    }
                        .confirmationDialog("Discard this list?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                            Button("Discard List", role: .destructive) {
                                Haptic.tap.play()
                                dismiss()
                            }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Next") {
                        if name.isEmpty {
                            Haptic.error.play()
                            isNaming = true
                        } else {
                            isReviewing = true
                        }
                    }
                        .disabled(!hasContent)
                }
            }
            .sheet(item: $guide) { guide in
                AppGuideView(steps: guide.steps) { changes in
                    askedSteps += guide.steps.map(\.id)
                    save(changes)
                }
            }
            .navigationDestination(isPresented: $isReviewing) { review }
            .onChange(of: isReviewing) { Haptic.tap.play() }
        }
        .interactiveDismissDisabled(hasContent)
    }

    /// The rules with the apps picked in this draft.
    private var draftRules: DeviceAppRules<AppSelection> {
        var rules = model.data.apps
        for (site, apps) in siteApps { rules.set(apps, forSite: site, commitmentDelay: 0, now: model.now) }
        return rules
    }

    /// Asks for the apps of a template that no list or template has asked for yet.
    private func chooseApps(of template: ListPreset) {
        guard model.isAuthorized else { return }
        let steps = switch template.apps {
        case .named: model.appsToChoose(for: template.domains, in: draftRules).map(AppGuideStep.init)
        case .everyGame: [AppGuideStep.games]
        }
        if !steps.isEmpty { guide = AppGuideRequest(steps: steps) }
    }

    private func save(_ changes: [String: AppSelection]) {
        for (step, apps) in changes {
            if step == AppGuideStep.games.id {
                games = apps
                selection = selection.union(apps)
            } else {
                siteApps[step] = apps
            }
        }
    }

    /// The apps of its websites leave with the websites.
    private func removeApps(of template: ListPreset) {
        guard case .everyGame = template.apps else { return }
        selection = selection.subtracting(games)
        games = AppSelection()
    }

    private var review: some View {
        let blockedApps = selection.union(list.mode == .block ? draftRules.desiredApps(blockedWith: list.domains) : AppSelection())
        return Form {
            AccessWarning(model: model)
            ListReview(list: list, content: phoneContent(of: list, selection: blockedApps), hasDeviceApps: blockedApps.hasApps,
                       commitmentDelay: model.state.commitmentDelay, isSyncOn: model.isSyncOn, now: model.now)
            if blockedApps.hasApps { Section("Apps") { AppRows(selection: blockedApps) } }
            if !list.domains.isEmpty { Section("Websites") { ForEach(list.domains, id: \.self) { Text($0) } } }
        }
        .navigationTitle("Review")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Create List", systemImage: "checkmark") {
                    Haptic.success.play()
                    list.name = name
                    // A website the user took off the draft again keeps no app.
                    let sites = Set(list.domains.map { SiteCatalog.app(for: $0).site })
                    model.create(list, selection: selection, siteApps: siteApps.filter { sites.contains($0.key) })
                    model.stopOffering(askedSteps.filter(sites.contains))
                    dismiss()
                }
            }
        }
    }
}

/// Each template adds its websites and apps, and takes them out again. Several can be on at once.
private struct TemplateSection: View {
    @Binding var list: BlocklistConfig
    let added: (ListPreset) -> Void
    let removed: (ListPreset) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    private var templates: [ListPreset] { ListMode.forMode(.block).presets }

    var body: some View {
        Section("Templates") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 300 : 150), spacing: 10)], spacing: 10) {
                ForEach(templates) { template in
                    let isOn = template.isIn(list)
                    Button { toggle(template) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isOn ? "checkmark" : template.icon)
                            Text(template.name)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 10)
                        .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)), in: .capsule)
                    }
                    .buttonStyle(DimWhenPressed())
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private func toggle(_ template: ListPreset) {
        Haptic.selection.play()
        if template.isIn(list) {
            let kept = Set(templates.filter { $0.id != template.id && $0.isIn(list) }.flatMap(\.domains))
            list.domains.removeAll { template.domains.contains($0) && !kept.contains($0) }
            removed(template)
        } else {
            list.domains += template.domains.filter { !list.domains.contains($0) }
            added(template)
        }
        // Keeps a name the user typed, and the first template's name while that template is on.
        if list.name.isEmpty || templates.contains(where: { $0.name == list.name && !$0.isIn(list) }) {
            list.name = templates.first { $0.isIn(list) }?.name ?? ""
        }
    }
}

private extension ListPreset {
    func isIn(_ list: BlocklistConfig) -> Bool { Set(domains).isSubset(of: list.domains) }
}
