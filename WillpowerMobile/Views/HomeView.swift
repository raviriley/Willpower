import SwiftUI
import WillpowerKit

/// The whole app: what is blocked now, and every list. Tapping a list starts it, and its pencil opens it for editing.
struct HomeView: View {
    enum Page: Hashable { case list(UUID), siteApps, settings, guide }

    let model: PhoneModel
    /// A list the user is still setting up. Nothing is saved until they confirm the review.
    @State var draft: BlocklistConfig?
    @State private var path: [Page] = []
    @State private var listToStart: BlocklistConfig?
    @State private var guide: AppGuideRequest?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                AccessWarning(model: model)

                ForEach(model.otherDevices.filter { !$0.isProtected }) { device in
                    Label("Blocking is off on \(device.name)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }

                ForEach(ActiveBlock.grouped(model.runningBlocks), id: \.[0].id) { blocks in
                    Section { BlockCard(model: model, blocks: blocks, onEdit: edit) }
                }

                let offered = model.isAuthorized ? model.appsToOffer : []
                if !offered.isEmpty {
                    Section {
                        SiteAppOffer(apps: offered) {
                            Haptic.tap.play()
                            guide = AppGuideRequest(steps: offered.map(AppGuideStep.init))
                        } onDecline: {
                            model.stopOffering(offered.map(\.site))
                        }
                    }
                }

                let blocklists = idleLists(.block), allowlists = idleLists(.allow)
                let hasBoth = !blocklists.isEmpty && !allowlists.isEmpty
                listSection(hasBoth ? "Blocklists" : nil, blocklists)
                listSection(hasBoth ? "Allowlists" : nil, allowlists)

                // A row and not an overlay, because warnings and waiting changes can show with it.
                if model.runningBlocks.isEmpty && model.lists.isEmpty {
                    Section { noLists.listRowBackground(Color.clear) }
                }

                if !model.state.pendingChanges.isEmpty || !model.listsLosingApps.isEmpty || !model.sitesLosingApps.isEmpty {
                    Section("Waiting Changes") {
                        ForEach(model.state.pendingChanges) { change in
                            PendingChangeRow(title: change.title(in: model.state), change: change) { model.undo(change) }
                        }
                        ForEach(model.listsLosingApps, id: \.list.id) { list, appliesAt in
                            PendingChangeRow(title: "Remove apps from \(list.name)", appliesAt: appliesAt) { model.undoSelection(for: list.id) }
                        }
                        ForEach(model.sitesLosingApps, id: \.app) { app, appliesAt in
                            PendingChangeRow(title: "Remove the app for \(app.name)", appliesAt: appliesAt) { model.undoSelection(for: app) }
                        }
                    }
                }
            }
            .contentMargins(.top, 8, for: .scrollContent)
            .navigationTitle("Willpower")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { path = [.settings] }
                }
                // Keeps the two apart, because they have nothing to do with each other.
                if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                ToolbarItem(placement: .topBarTrailing) {
                    newListButton
                }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .list(let id): ListEditorView(model: model, listId: id)
                case .siteApps: SiteAppsView(model: model)
                case .settings: SettingsView(model: model)
                case .guide: HardeningGuide(model: model)
                }
            }
        }
        // Opening a page and going back both count, also with the system's own back button.
        .onChange(of: path) { Haptic.tap.play() }
        .sheet(item: $guide) { guide in
            AppGuideView(steps: guide.steps, choices: model.siteChoices(for: guide.steps)) { changes in
                model.saveSiteApps(changes)
                // Skipping an app is an answer too.
                model.stopOffering(guide.steps.map(\.id))
            }
        }
        .sheet(item: $listToStart) { StartBlockView(model: model, list: $0) }
        .sheet(item: $draft) { NewListView(model: model, list: $0) }
    }

    private func idleLists(_ mode: BlocklistMode) -> [BlocklistConfig] {
        model.lists.filter { $0.mode == mode && model.block(for: $0.id) == nil }
    }

    private func edit(_ listId: UUID) { path = [.list(listId)] }

    private func start(_ list: BlocklistConfig) {
        Haptic.tap.play()
        listToStart = list
    }

    @ViewBuilder private func listSection(_ title: LocalizedStringKey?, _ lists: [BlocklistConfig]) -> some View {
        if !lists.isEmpty {
            Section {
                ForEach(lists) { list in
                    ListRow(name: list.name, content: phoneContent(of: list, selection: model.blockedApps(of: list)),
                            onStart: model.hasContent(list) ? { start(list) } : nil) { edit(list.id) }
                }
            } header: {
                if let title { Text(title) }
            }
        }
    }

    private var noLists: some View {
        ContentUnavailableView {
            Label("No Blocklists", systemImage: "shield")
        } description: {
            Text("A blocklist groups the apps and websites you want to block together.")
        } actions: {
            Button("New Blocklist") { create(.block) }
                .buttonStyle(.borderedProminent)
        }
    }

    /// A menu only when there is a choice.
    @ViewBuilder private var newListButton: some View {
        if model.settings.allowlistsEnabled {
            Menu("New List", systemImage: "plus") {
                ForEach([ListMode.forMode(.block), .forMode(.allow)], id: \.mode) { style in
                    Button(style.newLabel, systemImage: style.newIcon) { create(style.mode) }
                }
            }
            .menuStyle(.button)
            .buttonStyle(MenuPress())
        } else {
            Button("New List", systemImage: "plus") { create(.block) }
        }
    }

    private func create(_ mode: BlocklistMode) {
        Haptic.tap.play()
        draft = BlocklistConfig(name: "", domains: [], mode: mode)
    }
}

/// Two buttons side by side. The wide one starts the list, and the pencil edits it.
struct ListRow: View {
    let name: String
    let content: String
    /// Missing for an empty list. Tapping it opens the editor, because there is nothing to start.
    let onStart: (() -> Void)?
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onStart ?? onEdit) {
                HStack(spacing: 14) {
                    Image(systemName: "play.circle.fill")
                        .font(.title)
                        .foregroundStyle(onStart == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                        Text(content)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(DimWhenPressed())
            .accessibilityHint(onStart == nil ? "Opens this list" : "Sets up a block")
            EditButton(name: name, action: onEdit)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 8))
    }
}

/// Gray, so it does not compete with starting a block.
struct EditButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "pencil")
                // Fixed, or very large text makes the pencil outgrow its circle.
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(.quaternary, in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(DimWhenPressed())
        .accessibilityLabel("Edit \(name)")
    }
}

/// SwiftUI does not say when a menu opens, so this plays the haptic for the press that opens it.
struct MenuPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.tint)
            .opacity(configuration.isPressed ? 0.4 : 1)
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed { Haptic.tap.play() }
            }
    }
}

/// Two buttons in one row need their own style, or a tap anywhere in the row presses both.
struct DimWhenPressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.4 : 1)
    }
}

/// What a list blocks on this device. Mac apps and keywords stay out, because they do nothing here.
func phoneContent(of list: BlocklistConfig, selection: AppSelection) -> String {
    if list.mode == .allow { return allowedContent(list.domains.count) }
    return phoneContent(domains: list.domains.count, adult: list.blocksAdultContent, selection: selection)
}

private func allowedContent(_ websites: Int) -> String {
    websites == 0 ? "Allows no websites" : "Allows only \(counted(websites, "website"))"
}

func phoneContent(domains: Int, adult: Bool, selection: AppSelection) -> String {
    var parts: [String] = []
    if !selection.apps.isEmpty { parts.append(counted(selection.apps.count, "app")) }
    switch selection.categories.count {
    case 0: break
    case 1: parts.append("1 category")
    default: parts.append("\(selection.categories.count) categories")
    }
    if domains + selection.websites.count > 0 { parts.append(counted(domains + selection.websites.count, "website")) }
    if adult { parts.append("adult websites") }
    return parts.isEmpty ? "Nothing on this device" : parts.formatted(.list(type: .and))
}

/// Without Screen Time access nothing is blocked, which has to be impossible to miss.
struct AccessWarning: View {
    let model: PhoneModel

    var body: some View {
        if !model.isAuthorized {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Blocking is off on this device", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline)
                        .foregroundStyle(.red)
                    Text("Willpower needs Screen Time access to block apps and websites.")
                        .foregroundStyle(.secondary)
                    Button("Turn On Access") {
                        Haptic.tap.play()
                        Task { await model.requestAuthorization() }
                    }
                        .buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 4)
            }
        } else if !model.watchesAllSchedules {
            Label("This device has more schedules than iOS can watch. Some start only while Willpower is open.", systemImage: "calendar.badge.exclamationmark")
                .foregroundStyle(.orange)
        }
    }
}

struct BlockCard: View {
    let model: PhoneModel
    /// A group from `ActiveBlock.grouped`, so the mode, end, and lock of the first one count for all.
    let blocks: [ActiveBlock]
    let onEdit: (UUID) -> Void
    @State private var isConfirmingEnd = false

    private var block: ActiveBlock { blocks[0] }
    private var lists: [BlocklistConfig] { blocks.compactMap { model.list($0.blocklistId) } }
    private var selection: AppSelection {
        blocks.reduce(AppSelection()) { $0.union(model.data.apps.blocks[$1.id] ?? AppSelection()) }
    }
    private var websites: Int {
        Set(blocks.flatMap {
            $0.mode == .allow ? DaemonCore.openSites(of: $0, running: model.runningBlocks, now: model.now, inScreenTime: true) : $0.domains
        }).count
    }
    private var blocksAdultContent: Bool { blocks.contains(where: \.blocksAdultContent) }
    private var blocksNothingHere: Bool {
        block.mode == .block && websites == 0 && !blocksAdultContent && selection.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.name(of: blocks))
                    .font(.headline)
                Spacer()
                StatusBadge(text: block.isLocked ? "LOCKED" : "ACTIVE", color: block.isLocked ? .red : .orange)
                if blocks.count == 1, let list = lists.first {
                    EditButton(name: list.name) { onEdit(list.id) }
                        // Under the pencils of the other lists, without making the card taller.
                        .padding(.vertical, -8)
                        .padding(.trailing, -8)
                }
            }
            if let end = block.expiresAt {
                TimeRemainingView(expiresAt: end)
            }
            Text(block.mode == .allow
                 ? allowedContent(websites)
                 : phoneContent(domains: websites, adult: blocksAdultContent, selection: selection))
                .font(.subheadline)
                .foregroundStyle(blocksNothingHere ? .orange : .secondary)
            if blocksNothingHere {
                Text("Edit this list and pick apps to block them here too.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)

        if block.expiresAt != nil {
            Menu {
                ForEach([900, 1_800, 3_600, 7_200], id: \.self) { seconds in
                    Button("Add \(formatDuration(seconds))") {
                        Haptic.tap.play()
                        model.extend(blocks, seconds: seconds)
                    }
                }
            } label: {
                // The whole row opens the menu, like the button below it.
                Text("Extend")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(MenuPress())
        }
        if blocks.count > 1 {
            // A pencil next to the trigger's name would not say which list it opens.
            ForEach(lists) { list in
                Button("Edit \(list.name)") { onEdit(list.id) }
            }
        }
        if block.isLocked {
            // An unlock ends one block, so each needs its own. When none is left, one note is enough.
            ForEach(model.emergencyAvailability == .available ? blocks : [block]) { block in
                EmergencyUnlockView(viewModel: model, block: block, name: blocks.count > 1 ? name(of: block) : nil)
            }
        } else {
            Button("End Block", role: .destructive) {
                Haptic.tap.play()
                isConfirmingEnd = true
            }
            .confirmationDialog("End this block?", isPresented: $isConfirmingEnd, titleVisibility: .visible) {
                Button("End Block", role: .destructive) {
                    Haptic.tap.play()
                    blocks.forEach(model.end)
                }
            } message: {
                if model.isSyncOn && !block.isLocalOnly { Text("It ends on your other devices too.") }
            }
        }
    }

    private func name(of block: ActiveBlock) -> String? {
        model.list(block.blocklistId)?.name ?? block.domains.first
    }
}

struct StartBlockView: View {
    let model: PhoneModel
    let list: BlocklistConfig

    @Environment(\.dismiss) private var dismiss
    @State private var hours = 1
    @State private var minutes = 0
    @State private var isLocked = true
    @State private var isLocalOnly = false

    private var seconds: Int { hours * 3_600 + minutes * 60 }

    var body: some View {
        let closedSites = DaemonCore.closedSiteCount(starting: list, running: model.runningBlocks, now: model.now, inScreenTime: true)
        NavigationStack {
            Form {
                if closedSites > 0 {
                    Text(closedSitesNote(closedSites))
                        .foregroundStyle(.orange)
                }

                Section {
                    HStack(spacing: 0) {
                        Picker("Hours", selection: $hours) {
                            ForEach(0..<25, id: \.self) { Text($0 == 1 ? "1 hour" : "\($0) hours") }
                        }
                        Picker("Minutes", selection: $minutes) {
                            ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text("\($0) min") }
                        }
                    }
                    .pickerStyle(.wheel)
                    .frame(height: 150)
                } footer: {
                    Text(seconds == 0 ? "Pick how long the block runs." : "Ends \(formattedEnd(model.now.addingTimeInterval(TimeInterval(seconds)))).")
                }

                Section {
                    Toggle(isOn: $isLocked) {
                        Label("Lock Block", systemImage: isLocked ? "lock.fill" : "lock.open")
                    }
                } footer: {
                    Text(isLocked
                         ? "\(lockNote(hasEmergencyUnlock: model.isEmergencyUnlockEnabled)) Until it ends, you can't delete apps or change the date and time on this device."
                         : "You can end it at any time.")
                }

                if model.isSyncOn {
                    Section {
                        Toggle(isOn: $isLocalOnly) {
                            Label("This Device Only", systemImage: isLocalOnly ? "iphone" : "macbook.and.iphone")
                        }
                    } footer: {
                        Text(isLocalOnly ? "The block starts only on this device." : "The block starts on all your devices.")
                    }
                }
            }
            .navigationTitle(list.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Haptic.tap.play()
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    (isLocked ? Haptic.lock : .success).play()
                    model.start(list, seconds: seconds, isLocked: isLocked, isLocalOnly: model.isSyncOn && isLocalOnly)
                    dismiss()
                } label: {
                    Text("Start Block")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(seconds == 0 || !model.isAuthorized)
                .padding()
            }
        }
    }
}
