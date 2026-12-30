import FamilyControls
import ManagedSettings
import SwiftUI
import WillpowerKit

/// One app to choose, and how to ask for it.
struct AppGuideStep: Identifiable, Hashable {
    /// `SiteApp.site`, or the name of a category.
    let id: String
    let name: String
    let prompt: String

    init(_ app: SiteApp) {
        id = app.site
        name = app.name
        prompt = app.appName.map { "Search for \($0) and tap its circle" } ?? "Search for the app of \(app.site) and tap its circle"
    }

    private init(category: String) {
        id = category
        name = category
        prompt = "Tap the circle next to \(category)"
    }

    static let games = AppGuideStep(category: "Games")
}

/// Opens the guide as a sheet.
struct AppGuideRequest: Identifiable {
    let id = UUID()
    let steps: [AppGuideStep]
}

/// Apple's app picker with a bar above it that asks for one app at a time. The picker is part of this screen, so the bar
/// stays visible while the user searches.
struct AppGuideView: View {
    let steps: [AppGuideStep]
    /// Gets the steps that changed.
    let onDone: ([String: AppSelection]) -> Void

    @State private var guide: AppGuide<AppSelection>
    @State private var picked = FamilyActivitySelection()
    @State private var hasPickedWebsite = false
    @State private var isConfirmingDiscard = false
    @Environment(\.dismiss) private var dismiss

    init(steps: [AppGuideStep], choices: [String: AppSelection] = [:], onDone: @escaping ([String: AppSelection]) -> Void) {
        self.steps = steps
        self.onDone = onDone
        _guide = State(initialValue: AppGuide(steps: steps.map(\.id), choices: choices))
    }

    private var step: AppGuideStep? { steps.first { $0.id == guide.current } }
    private var isFilled: Bool { step.map { !guide.choice(for: $0.id).isEmpty } ?? false }

    private var title: String {
        guard let step else { return guide.choices.isEmpty ? "No apps chosen" : "All set. Tap the checkmark to save." }
        if hasPickedWebsite { return "That is a website. Choose the \(step.name) app instead." }
        return isFilled ? "\(step.name) has an app. Add another one or remove it." : step.prompt
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                bar
                FamilyActivityPicker(selection: $picked)
                    .id(guide.pickerNumber)
                    .ignoresSafeArea(edges: .bottom)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(steps.count == 1 ? "Choose App" : "Choose Apps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Haptic.tap.play()
                        if guide.changes.isEmpty { dismiss() } else { isConfirmingDiscard = true }
                    }
                        .confirmationDialog("Discard these apps?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                            Button("Discard Apps", role: .destructive) {
                                Haptic.tap.play()
                                dismiss()
                            }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        Haptic.success.play()
                        onDone(guide.changes)
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled(!guide.changes.isEmpty)
        .onChange(of: picked) { _, picked in pick(AppSelection(picked)) }
        .onChange(of: guide.pickerNumber) { picked = FamilyActivitySelection() }
        .onChange(of: title) { _, title in AccessibilityNotification.Announcement(title).post() }
    }

    private var bar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(hasPickedWebsite ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if step != nil {
                    Button(isFilled ? "Remove" : "Skip") {
                        Haptic.tap.play()
                        hasPickedWebsite = false
                        if isFilled { guide.clear() } else { guide.skip() }
                    }
                }
            }
            .padding(.horizontal)
            if steps.count > 1 { chips }
        }
        .padding(.vertical, 10)
        // Larger text would leave no room for the picker.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(steps) { step in
                        Button {
                            Haptic.selection.play()
                            hasPickedWebsite = false
                            guide.open(step.id)
                        } label: {
                            Chip(name: step.name, apps: guide.choice(for: step.id), isCurrent: step.id == guide.current)
                        }
                        .buttonStyle(DimWhenPressed())
                    }
                }
                .padding(.horizontal)
            }
            .scrollIndicators(.hidden)
            .onChange(of: guide.current) { _, current in
                withAnimation { proxy.scrollTo(current, anchor: .center) }
            }
        }
    }

    private func pick(_ selection: AppSelection) {
        // The picker also offers websites, and nothing hides them.
        guard selection.websites.isEmpty else {
            Haptic.error.play()
            hasPickedWebsite = true
            guide.replacePicker()
            return
        }
        // A new picker starts empty, which is not an answer.
        if !selection.isEmpty { hasPickedWebsite = false }
        let choices = guide.choices
        guide.pick(selection)
        if guide.choices != choices { Haptic.selection.play() }
    }
}

/// Shows the icon of the chosen app, because only the user can tell whether it is the right one.
private struct Chip: View {
    let name: String
    let apps: AppSelection
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 6) {
            if apps.isEmpty {
                Image(systemName: isCurrent ? "magnifyingglass" : "circle.dashed")
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            } else {
                ForEach(apps.categories.inStableOrder, id: \.self) { token in icon { Label(token) } }
                ForEach(apps.apps.inStableOrder, id: \.self) { token in icon { Label(token) } }
            }
            Text(name)
                .fontWeight(isCurrent ? .semibold : .regular)
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .frame(minHeight: 40)
        .background(isCurrent ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)), in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(apps.isEmpty ? "No app" : "App chosen")
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }

    private func icon(@ViewBuilder _ label: @escaping () -> some View) -> some View {
        SteadyLabel(label: label).labelStyle(.iconOnly)
    }
}
