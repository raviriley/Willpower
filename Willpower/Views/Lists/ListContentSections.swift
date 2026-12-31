import SwiftUI
import WillpowerKit

/// Shows what is on a list, without controls to change it.
struct ListContentSections: View {
    let list: BlocklistConfig
    var activeBlock: ActiveBlock?
    /// Browsers whose tabs Willpower may not read.
    var deniedBrowsers: [String] = []

    var body: some View {
        if !list.domains.isEmpty {
            Section("\(ListMode.forMode(list.mode).domainTitle) (\(list.domains.count))") {
                ForEach(list.domains, id: \.self) { domain in
                    HStack {
                        Text(domain)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        if list.mode == .allow, let activeBlock, !activeBlock.allowsAdditions && !activeBlock.domains.contains(domain) {
                            Text("Allowed after this block ends")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if !list.apps.isEmpty {
            Section("Blocked Apps (\(list.apps.count))") {
                ForEach(list.apps) { app in
                    HStack {
                        AppIcon(bundleIdentifier: app.bundleIdentifier)
                        Text(app.name)
                    }
                }
            }
        }
        if !list.keywords.isEmpty {
            Section("Blocked Keywords (\(list.keywords.count))") {
                ForEach(list.keywords, id: \.self) { Text($0) }
                UnreadableTabsNote(browsers: deniedBrowsers)
            }
        }
        if list.blocksAdultContent {
            Section { LabeledContent("Block adult websites", value: "On") }
        }
    }
}

/// Says in which browsers keywords do nothing.
struct UnreadableTabsNote: View {
    let browsers: [String]

    var body: some View {
        if !browsers.isEmpty {
            Text("Willpower can't see \(browsers.formatted(.list(type: .and))) tabs, so keywords don't work there. Allow access in Settings.")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }
}
