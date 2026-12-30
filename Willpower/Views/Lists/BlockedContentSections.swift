import SwiftUI
import WillpowerKit

/// The parts of a blocklist beyond domains: apps, keywords, and adult sites.
struct BlockedContentSections: View {
    let list: BlocklistConfig
    let activeBlock: ActiveBlock?
    /// Browsers whose tabs Willpower may not read.
    let deniedBrowsers: [String]
    let onChange: ((inout BlocklistConfig) -> Void) -> Void

    @State private var isPickingApps = false
    @State private var newKeyword = ""
    @State private var keywordError: String?

    var body: some View {
        Section {
            ForEach(list.apps) { app in
                HStack {
                    AppIcon(bundleIdentifier: app.bundleIdentifier)
                    Text(app.name)
                    Spacer()
                    RemoveButton(isLocked: activeBlock?.apps.contains { $0.id == app.id } == true) {
                        onChange { $0.apps.removeAll { $0.id == app.id } }
                    }
                }
            }
            Button("Add Apps…", systemImage: "plus") { isPickingApps = true }
        } header: {
            Text("Blocked Apps (\(list.apps.count))")
        } footer: {
            Text(activeBlock == nil
                 ? "Open apps get a minute to save and quit when the block starts."
                 : "An app you add now closes right away, without saving.")
                .foregroundStyle(activeBlock == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange.opacity(0.8)))
        }
        .sheet(isPresented: $isPickingApps) {
            AppPickerSheet(existing: list.apps) { apps in
                onChange { $0.apps += apps }
            }
        }

        Section {
            ForEach(list.keywords, id: \.self) { keyword in
                HStack {
                    Text(keyword)
                    Spacer()
                    RemoveButton(isLocked: activeBlock?.keywords.contains(keyword) == true) {
                        onChange { $0.keywords.removeAll { $0 == keyword } }
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Add keyword", text: $newKeyword)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addKeywords)
                Button("Add keyword", systemImage: "plus.circle.fill", action: addKeywords)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(isKeywordBlank ? Color.secondary : Color.accentColor)
                    .disabled(isKeywordBlank)
            }
            if let keywordError {
                Text(keywordError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if !list.keywords.isEmpty && !deniedBrowsers.isEmpty {
                Text("Willpower can't see \(deniedBrowsers.formatted(.list(type: .and))) tabs, so keywords don't work there. Allow access in Settings.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Blocked Keywords (\(list.keywords.count))")
        } footer: {
            Text("Blocks any page with a keyword in its address or title.")
                .foregroundStyle(.secondary)
        }

        Section {
            Toggle(isOn: Binding(
                get: { list.blocksAdultContent },
                set: { value in onChange { $0.blocksAdultContent = value } }
            )) {
                Text("Block adult websites")
                Text("Covers about 77,000 known websites")
            }
            .disabled(activeBlock?.blocksAdultContent == true)
        }
    }

    private var isKeywordBlank: Bool { newKeyword.trimmingCharacters(in: .whitespaces).isEmpty }

    private func addKeywords() {
        guard !isKeywordBlank else { return }
        let added = KeywordParser.keywords(in: newKeyword, existing: list.keywords)
        guard !added.isEmpty else {
            keywordError = "Use a new keyword of at least \(TabRules.minimumKeywordLength) characters."
            return
        }
        keywordError = nil
        newKeyword = ""
        onChange { $0.keywords += added }
    }
}

struct RemoveButton: View {
    let isLocked: Bool
    var lockedHelp = "Cannot remove while blocklist is active"
    let action: () -> Void

    var body: some View {
        if isLocked {
            Image(systemName: "lock.fill")
                .foregroundStyle(.secondary)
                .help(lockedHelp)
        } else {
            Button("Remove", systemImage: "minus.circle.fill", role: .destructive, action: action)
                .labelStyle(.iconOnly)
                .foregroundStyle(.red.opacity(0.8))
                .buttonStyle(.plain)
        }
    }
}

struct AppIcon: View {
    let bundleIdentifier: String
    var size: CGFloat = 20

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: size, height: size)
        } else {
            Image(systemName: "app.dashed")
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}
