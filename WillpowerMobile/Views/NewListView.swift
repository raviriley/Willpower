import SwiftUI
import WillpowerKit

/// Sets up a new list in two steps: fill it in, then review it. Only the checkmark saves it.
struct NewListView: View {
    let model: PhoneModel
    @State var list: BlocklistConfig

    @Environment(\.dismiss) private var dismiss
    @State private var selection = AppSelection()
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
                if list.mode == .block { TemplateSection(list: $list) }
                ListFields(list: list, selection: selection, commitmentDelay: model.state.commitmentDelay,
                           pickerHint: model.isAuthorized ? pickerHint : nil,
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
            .navigationDestination(isPresented: $isReviewing) { review }
            .onChange(of: isReviewing) { Haptic.tap.play() }
        }
        .interactiveDismissDisabled(hasContent)
    }

    private var pickerHint: String? { style.presets.first { $0.pickerHint != nil && $0.isIn(list) }?.pickerHint }

    private var review: some View {
        Form {
            AccessWarning(model: model)
            ListReview(list: list, content: phoneContent(of: list, selection: selection), hasDeviceApps: selection.hasApps,
                       commitmentDelay: model.state.commitmentDelay, isSyncOn: model.isSyncOn, now: model.now)
            if selection.hasApps { Section("Apps") { AppRows(selection: selection) } }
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

/// Each template adds its websites, and takes them out again. Several can be on at once.
private struct TemplateSection: View {
    @Binding var list: BlocklistConfig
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
        } else {
            list.domains += template.domains.filter { !list.domains.contains($0) }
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
