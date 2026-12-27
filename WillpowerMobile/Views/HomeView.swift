import SwiftUI
import WillpowerKit

struct HomeView: View {
    let model: PhoneModel
    @State private var listToStart: BlocklistConfig?

    var body: some View {
        NavigationStack {
            List {
                AccessWarning(model: model)

                ForEach(model.otherDevices.filter { !$0.isProtected }) { device in
                    Label("Blocking is off on \(device.name)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }

                ForEach(model.runningBlocks) { block in
                    Section { BlockCard(model: model, block: block) }
                }

                if !startable.isEmpty {
                    Section("Start a Block") {
                        ForEach(startable) { list in
                            Button { listToStart = list } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(list.name)
                                            .foregroundStyle(Color.primary)
                                        Text(phoneContent(of: list, selection: model.selection(for: list.id)))
                                            .font(.caption)
                                            .foregroundStyle(Color.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }

                // A row and not an overlay, because warnings and waiting changes can show with it.
                if model.runningBlocks.isEmpty && startable.isEmpty && model.isAuthorized {
                    Section {
                        ContentUnavailableView("Nothing to Block Yet", systemImage: "shield",
                                               description: Text("Add apps and websites in Lists, then start a block here."))
                            .listRowBackground(Color.clear)
                    }
                }

                if !model.state.pendingChanges.isEmpty || !model.listsLosingApps.isEmpty {
                    Section("Waiting Changes") {
                        ForEach(model.state.pendingChanges) { change in
                            PendingChangeRow(title: change.title(in: model.state), change: change) { model.undo(change) }
                        }
                        ForEach(model.listsLosingApps, id: \.list.id) { list, appliesAt in
                            PendingChangeRow(title: "Remove apps from \(list.name)", appliesAt: appliesAt) { model.undoSelection(for: list.id) }
                        }
                    }
                }
            }
            .navigationTitle("Willpower")
            .sheet(item: $listToStart) { StartBlockView(model: model, list: $0) }
        }
    }

    private var startable: [BlocklistConfig] {
        model.lists.filter { model.hasContent($0) && model.block(for: $0.id) == nil }
    }
}

/// What a list blocks on this device. Mac apps and keywords stay out, because they do nothing here.
func phoneContent(of list: BlocklistConfig, selection: AppSelection) -> String {
    if list.mode == .allow { return "Allows only \(counted(list.domains.count, "website"))" }
    return phoneContent(domains: list.domains.count, adult: list.blocksAdultContent, selection: selection)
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
                    Button("Turn On Access") { Task { await model.requestAuthorization() } }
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
    let block: ActiveBlock
    @State private var isConfirmingEnd = false

    private var selection: AppSelection { model.data.apps.blocks[block.id] ?? AppSelection() }
    private var blocksNothingHere: Bool {
        block.mode == .block && block.domains.isEmpty && !block.blocksAdultContent && selection.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.name(of: block))
                    .font(.headline)
                Spacer()
                StatusBadge(text: block.isLocked ? "LOCKED" : "ACTIVE", color: block.isLocked ? .red : .orange)
            }
            if let end = block.expiresAt {
                TimeRemainingView(expiresAt: end)
            }
            Text(block.mode == .allow
                 ? "Allows only \(counted(DaemonCore.openSites(of: block, running: model.runningBlocks, now: model.now).count, "website"))"
                 : phoneContent(domains: block.domains.count, adult: block.blocksAdultContent, selection: selection))
                .font(.subheadline)
                .foregroundStyle(blocksNothingHere ? .orange : .secondary)
            if blocksNothingHere {
                Text("Pick apps for this list to block them here too.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)

        if block.expiresAt != nil {
            Menu("Extend") {
                ForEach([900, 1_800, 3_600, 7_200], id: \.self) { seconds in
                    Button("Add \(formatDuration(seconds))") { model.extend(block, seconds: seconds) }
                }
            }
        }
        if block.isLocked {
            EmergencyUnlockView(viewModel: model, block: block)
        } else {
            Button("End Block", role: .destructive) { isConfirmingEnd = true }
                .confirmationDialog("End this block?", isPresented: $isConfirmingEnd, titleVisibility: .visible) {
                    Button("End Block", role: .destructive) { model.end(block) }
                } message: {
                    if model.isSyncOn && !block.isLocalOnly { Text("It ends on your other devices too.") }
                }
        }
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
        let closedSites = DaemonCore.closedSiteCount(starting: list, running: model.runningBlocks, now: model.now)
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
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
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
