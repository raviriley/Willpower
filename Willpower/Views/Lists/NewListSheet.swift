import SwiftUI
import WillpowerKit

/// Sets up a new list in two steps: fill it in, then review it. Only the checkmark saves it.
struct NewListSheet: View {
    let viewModel: WillpowerViewModel
    @State var list: BlocklistConfig

    @Environment(\.dismiss) private var dismiss
    @State private var isReviewing = false
    @State private var isConfirmingDiscard = false
    @State private var deniedBrowsers: [String] = []
    /// Looks for the apps templates add. `installed` has the result.
    @State private var scan: Task<[InstalledApp], Never>?
    @State private var installed: [InstalledApp] = []

    private var style: ListMode { .forMode(list.mode) }
    private var name: String { list.name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Form {
                if isReviewing { review } else { fields }
            }
            .formStyle(.grouped)
        }
        .frame(width: 520, height: 620)
        .interactiveDismissDisabled(list.hasContent)
        .task { deniedBrowsers = await BrowserMonitor.Browser.deniedAndRunning().map(\.rawValue) }
        .task {
            guard list.mode == .block, scan == nil else { return }
            let scan = Task.detached { InstalledApps.all() }
            self.scan = scan
            installed = await scan.value
        }
        .confirmationDialog("Discard this list?", isPresented: $isConfirmingDiscard) {
            Button("Discard List", role: .destructive) { dismiss() }
        }
    }

    private var header: some View {
        HStack {
            if isReviewing {
                Button("Back") { isReviewing = false }
            } else {
                Button("Cancel") { if list.hasContent { isConfirmingDiscard = true } else { dismiss() } }
                    .keyboardShortcut(.cancelAction)
            }
            Spacer()
            if isReviewing {
                Button("Create List", systemImage: "checkmark") {
                    list.name = name
                    viewModel.createList(list)
                    dismiss()
                }
                .labelStyle(.iconOnly)
                .help("Create List")
                .buttonStyle(.borderedProminent)
            } else {
                Button("Next") { isReviewing = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(!list.hasContent || name.isEmpty)
            }
        }
        .controlSize(.large)
        .overlay {
            Text(isReviewing ? "Review" : style.newLabel)
                .font(.headline)
        }
        .padding(16)
    }

    @ViewBuilder private var fields: some View {
        Section("Name") {
            TextField(style.namePlaceholder, text: $list.name)
                .textFieldStyle(.plain)
        }
        if !list.hasContent { templates }
        DomainsSection(list: list, onChange: change)
        if list.mode == .block {
            BlockedContentSections(list: list, activeBlock: nil, deniedBrowsers: deniedBrowsers, onChange: change)
        } else {
            StrictModeSection(isStrict: $list.isStrict, block: nil, commitmentDelay: viewModel.commitmentDelay)
        }
    }

    private var templates: some View {
        Section("Start from Template") {
            ForEach(style.presets) { preset in
                Button { apply(preset) } label: {
                    HStack {
                        Image(systemName: preset.icon)
                            .foregroundStyle(style.tint)
                            .frame(width: 24)
                        VStack(alignment: .leading) {
                            Text(preset.name)
                            Text(summary(of: preset))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "plus.circle")
                            .foregroundStyle(style.tint)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var review: some View {
        ListReview(list: list, content: list.contentSummary, commitmentDelay: viewModel.commitmentDelay, isSyncOn: viewModel.isSyncOn, now: viewModel.now)
        if !list.apps.isEmpty {
            Section("Apps") {
                ForEach(list.apps) { app in
                    HStack {
                        AppIcon(bundleIdentifier: app.bundleIdentifier)
                        Text(app.name)
                    }
                }
            }
        }
        if !list.keywords.isEmpty {
            Section("Keywords") { ForEach(list.keywords, id: \.self) { Text($0) } }
        }
        if !list.domains.isEmpty {
            Section("Websites") { ForEach(list.domains, id: \.self) { Text($0) } }
        }
    }

    private func change(_ edit: (inout BlocklistConfig) -> Void) { edit(&list) }

    private func summary(of preset: ListPreset) -> String {
        let apps = preset.apps(in: installed)
        let websites = counted(preset.domains.count, "website")
        return "\(apps.isEmpty ? websites : "\(websites) and \(counted(apps.count, "app"))")\(preset.subtitle.map { " \($0)" } ?? "")"
    }

    private func apply(_ preset: ListPreset) {
        Task {
            let installed = await scan?.value ?? []
            // A second click can arrive while the first one waits.
            guard !list.hasContent else { return }
            if name.isEmpty || name == style.defaultName { list.name = preset.name }
            list.domains = preset.domains
            list.apps = preset.apps(in: installed)
        }
    }
}

private extension ListPreset {
    func apps(in installed: [InstalledApp]) -> [BlockedApp] {
        switch apps {
        case .named(let names): installed.map(\.app).filter { AppBlocking.isApp(named: $0.name, oneOf: names) }
        case .everyGame: installed.filter(\.isGame).map(\.app)
        }
    }
}
