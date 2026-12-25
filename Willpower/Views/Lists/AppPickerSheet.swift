import SwiftUI
import UniformTypeIdentifiers
import WillpowerKit

/// Lets the user tick installed apps to add to a list.
struct AppPickerSheet: View {
    let existing: [BlockedApp]
    let onAdd: ([BlockedApp]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var apps: [InstalledApp]?
    @State private var selected: Set<String> = []
    @State private var search = ""
    @State private var isChoosingFile = false
    @State private var fileError: String?

    init(existing: [BlockedApp], apps: [InstalledApp]? = nil, onAdd: @escaping ([BlockedApp]) -> Void) {
        self.existing = existing
        self.onAdd = onAdd
        _apps = State(initialValue: apps)
    }

    private var available: [InstalledApp] {
        let taken = Set(existing.map(\.id))
        return (apps ?? []).filter { !taken.contains($0.id) }
    }

    private var shown: [InstalledApp] {
        search.isEmpty ? available : available.filter { $0.app.name.localizedCaseInsensitiveContains(search) }
    }

    private var games: [InstalledApp] { available.filter(\.isGame) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search apps", text: $search)
                    .textFieldStyle(.roundedBorder)
                if !games.isEmpty {
                    Button("Select Games (\(games.count))") {
                        selected.formUnion(games.map(\.id))
                    }
                }
            }
            .padding()

            if apps == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if shown.isEmpty {
                ContentUnavailableView.search(text: search)
                    .frame(maxHeight: .infinity)
            } else {
                List(shown) { item in
                    Toggle(isOn: selection(item.id)) {
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                                .resizable()
                                .frame(width: 24, height: 24)
                            Text(item.app.name)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
                .listStyle(.inset)
            }

            if let fileError {
                Text(fileError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.top, 8)
            }

            Divider()

            HStack {
                Button("Choose Another App…") { isChoosingFile = true }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(selected.isEmpty ? "Add" : "Add \(counted(selected.count, "App"))") {
                    onAdd(available.filter { selected.contains($0.id) }.map(\.app))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty)
            }
            .padding()
        }
        .frame(width: 460, height: 520)
        .task {
            guard apps == nil else { return }
            apps = await Task.detached { InstalledApps.all() }.value
        }
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.application]) { result in
            guard case .success(let url) = result else { return }
            choose(url)
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
    }

    private func selection(_ id: String) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: { if $0 { selected.insert(id) } else { selected.remove(id) } })
    }

    private func choose(_ url: URL) {
        guard let item = InstalledApps.app(at: url) else {
            fileError = "Willpower can't tell which app this is."
            return
        }
        guard !AppBlocking.protectedApps.contains(item.id) else {
            fileError = "\(item.app.name) can't be blocked because macOS or Willpower needs it."
            return
        }
        fileError = nil
        if !(apps ?? []).contains(where: { $0.id == item.id }) { apps = [item] + (apps ?? []) }
        search = ""
        selected.insert(item.id)
    }
}
