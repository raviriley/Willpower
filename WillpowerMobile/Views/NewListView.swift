import SwiftUI
import WillpowerKit

/// Sets up a new list in two steps: fill it in, then review it. Only the checkmark saves it.
struct NewListView: View {
    let model: PhoneModel
    @State var list: BlocklistConfig

    @Environment(\.dismiss) private var dismiss
    @State private var selection = AppSelection()
    /// The template whose apps the user is choosing, and what they chose for each one.
    @State private var openTemplate: ListPreset?
    @State private var templateApps: [ListPreset.ID: AppSelection] = [:]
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
                if list.mode == .block { TemplateSection(list: $list, added: { openTemplate = $0 }, removed: removeApps) }
                ListFields(list: list, selection: selection, deviceApps: model.data.apps, commitmentDelay: model.state.commitmentDelay,
                           template: model.isAuthorized ? $openTemplate : .constant(nil),
                           change: { $0(&list) }, select: select)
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
            .navigationDestination(isPresented: $isReviewing) { review }
            .onChange(of: isReviewing) { Haptic.tap.play() }
        }
        .interactiveDismissDisabled(hasContent)
    }

    private func select(_ chosen: AppSelection) {
        if let openTemplate { credit(chosen.subtracting(selection), to: openTemplate) }
        selection = chosen
    }

    /// iOS hides which app is which. So when a template that is still on asks for one of the same apps, such as Reddit,
    /// it takes them all over.
    private func removeApps(of template: ListPreset) {
        if openTemplate?.id == template.id { openTemplate = nil }
        guard let apps = templateApps.removeValue(forKey: template.id) else { return }
        if let other = style.presets.first(where: { $0.id != template.id && $0.isIn(list) && $0.sharesApps(with: template) }) {
            credit(apps, to: other)
        } else {
            selection = selection.subtracting(apps)
        }
    }

    private func credit(_ apps: AppSelection, to template: ListPreset) {
        templateApps[template.id] = templateApps[template.id]?.union(apps) ?? apps
    }

    private var review: some View {
        let blockedApps = selection.union(list.mode == .block ? model.data.apps.desiredApps(blockedWith: list.domains) : AppSelection())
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
                    model.create(list, selection: selection)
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

    func sharesApps(with other: ListPreset) -> Bool {
        guard case .named(let names) = apps, case .named(let others) = other.apps else { return false }
        return !Set(names).isDisjoint(with: others)
    }
}
