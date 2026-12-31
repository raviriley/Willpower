import SwiftUI
import WillpowerKit

/// The parts of a blocklist being edited beyond domains: apps, keywords, and adult sites.
struct BlockedContentSections: View {
    @Binding var list: BlocklistConfig
    @Binding var entry: ListEntry
    let activeBlock: ActiveBlock?
    /// Browsers whose tabs Willpower may not read.
    let deniedBrowsers: [String]

    @State private var isPickingApps = false

    var body: some View {
        Section {
            ForEach(list.apps) { app in
                HStack {
                    AppIcon(bundleIdentifier: app.bundleIdentifier)
                    Text(app.name)
                    Spacer()
                    RemoveButton(isLocked: activeBlock?.apps.contains { $0.id == app.id } == true) {
                        list.apps.removeAll { $0.id == app.id }
                    }
                }
            }
            Button("Add Apps…", systemImage: "plus") { isPickingApps = true }
        } header: {
            Text("Blocked Apps (\(list.apps.count))")
        } footer: {
            Text(activeBlock == nil
                 ? "Open apps get a minute to save and quit when the block starts."
                 : "An app you add closes as soon as you save this list, without saving your work in it.")
                .foregroundStyle(activeBlock == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange.opacity(0.8)))
        }
        .sheet(isPresented: $isPickingApps) {
            AppPickerSheet(existing: list.apps) { apps in
                list.apps += apps
            }
        }

        Section {
            ForEach(list.keywords, id: \.self) { keyword in
                HStack {
                    Text(keyword)
                    Spacer()
                    RemoveButton(isLocked: activeBlock?.keywords.contains(keyword) == true) {
                        list.keywords.removeAll { $0 == keyword }
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Add keyword", text: $entry.keyword)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addKeywords)
                Button("Add keyword", systemImage: "plus.circle.fill", action: addKeywords)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(entry.isKeywordBlank ? Color.secondary : Color.accentColor)
                    .disabled(entry.isKeywordBlank)
            }
            if let keywordError = entry.keywordError {
                Text(keywordError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if !list.keywords.isEmpty { UnreadableTabsNote(browsers: deniedBrowsers) }
        } header: {
            Text("Blocked Keywords (\(list.keywords.count))")
        } footer: {
            Text("Blocks any page with a keyword in its address or title.")
                .foregroundStyle(.secondary)
        }

        Section {
            Toggle("Block adult websites", isOn: $list.blocksAdultContent)
                .disabled(activeBlock?.blocksAdultContent == true)
        }
    }

    private func addKeywords() { entry.addKeywords(to: &list) }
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
