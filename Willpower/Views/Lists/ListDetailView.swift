import SwiftUI
import WillpowerKit


struct ListDetailView: View {
    @Bindable var viewModel: WillpowerViewModel
    let listId: UUID
    let mode: BlocklistMode
    private var style: ListMode { .forMode(mode) }

    @State private var isShowingDeactivateConfirmation = false
    @State private var isShowingDeleteConfirmation = false

    @State private var name: String = ""
    @State private var nameError: String?
    @State private var deniedBrowsers: [String] = []
    @State private var newDomain: String = ""
    @State private var domainError: (message: String, input: String)?

    var blocklist: BlocklistConfig? {
        viewModel.blocklists.first { $0.id == listId }
    }

    private var domains: [String] { blocklist?.domains ?? [] }

    var activeBlock: ActiveBlock? {
        guard let blocklist else { return nil }
        return viewModel.activeBlock(for: blocklist)
    }

    var isBlocklistActive: Bool {
        activeBlock != nil
    }

    func canDeleteDomain(_ domain: String) -> Bool {
        if mode == .allow || !isBlocklistActive { return true }
        return !(activeBlock?.domains.contains(domain) ?? true)
    }

    var targetingTriggers: [IndependentTrigger] {
        guard let blocklist else { return [] }
        return viewModel.independentTriggers.filter { trigger in
            trigger.urlPatterns.contains { pattern in
                if case .activateBlocklist(let targetId) = pattern.blockAction {
                    return targetId == blocklist.id
                }
                return false
            }
        }
    }

    var body: some View {
        Group {
            if let blocklist {
                Form {
                    if let caution = style.caution {
                        Section {
                            HStack(spacing: 12) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.title3)
                                Text(.init(caution))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    Section("Name") {
                        TextField(style.namePlaceholder, text: $name)
                            .textFieldStyle(.plain)
                            .onChange(of: name) { _, _ in saveName() }
                        if let nameError {
                            Text(nameError).font(.caption).foregroundStyle(.red)
                        }
                    }

                    if let change = viewModel.pendingChange(forList: listId) {
                        Section {
                            PendingChangeRow(title: "Part of this list is waiting to loosen", change: change) { viewModel.undo(change) }
                        } footer: {
                            Text("Until then the stricter rules stay on, even though they are not shown here.")
                                .foregroundStyle(.secondary)
                        }
                    }

                    if mode == .allow {
                        Section {
                            Toggle("Allow sites I add during a block right away", isOn: Binding(
                                get: { blocklist.allowsAdditionsDuringBlock },
                                set: { value in
                                    var updated = blocklist
                                    updated.allowsAdditionsDuringBlock = value
                                    viewModel.updateBlocklist(updated)
                                }
                            ))
                            .disabled(isBlocklistActive)
                            Text(blocklist.allowsAdditionsDuringBlock
                                 ? "Sites you add during a block become available immediately."
                                 : "Sites you add during a block become available after that block ends.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section("Status") {
                        if let activeBlock {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        StatusBadge(
                                            text: activeBlock.isLocked ? "LOCKED" : "ACTIVE",
                                            color: activeBlock.isLocked ? style.lockedTint : style.activeTint
                                        )
                                        if mode == .allow {
                                            StatusBadge(text: "ALLOW LIST", color: .green)
                                        }
                                        Text(activeBlock.reason.displayName)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if let expiresAt = activeBlock.expiresAt {
                                        HStack(spacing: 4) {
                                            Image(systemName: "clock")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            TimeRemainingView(expiresAt: expiresAt)
                                        }
                                    } else {
                                        Text("Indefinite duration")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if activeBlock.isLocked {
                                    Image(systemName: "lock.fill")
                                        .font(.title2)
                                        .foregroundStyle(style.lockedTint)
                                }
                            }
                            .padding(.vertical, 4)

                            if activeBlock.expiresAt != nil {
                                Button("Extend…") {
                                    viewModel.activationTarget = ActivationTarget(listId: listId, mode: mode)
                                }
                            }

                            if activeBlock.isLocked {
                                Label {
                                    Text(style.lockedDescription)
                                        .font(.callout)
                                } icon: {
                                    Image(systemName: "info.circle")
                                }
                                .foregroundStyle(.secondary)
                                EmergencyUnlockView(viewModel: viewModel, block: activeBlock)
                            } else {
                                Button(style.deactivateLabel, role: .destructive) {
                                    isShowingDeactivateConfirmation = true
                                }
                            }
                        } else {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Inactive")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(style.inactiveDescription)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 4)

                            Button {
                                viewModel.activationTarget = ActivationTarget(listId: listId, mode: mode)
                            } label: {
                                HStack {
                                    Image(systemName: style.activationIcon)
                                    Text("Activate Now")
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(mode == .allow ? style.tint : nil)
                            .controlSize(.large)
                            .disabled(!blocklist.hasContent)
                        }
                    }

                    Section {
                        if blocklist.triggers.isEmpty && targetingTriggers.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Image(systemName: "bolt.slash")
                                        .foregroundStyle(.secondary)
                                    Text("No triggers configured")
                                        .foregroundStyle(.secondary)
                                }
                                Text(style.triggerDescription)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        } else {
                            ForEach(blocklist.triggers) { trigger in
                                TriggerSummaryRow(
                                    trigger: trigger,
                                    blocklist: blocklist,
                                    viewModel: viewModel
                                )
                            }

                            ForEach(targetingTriggers) { trigger in
                                IndependentTriggerSummaryRow(
                                    trigger: trigger,
                                    viewModel: viewModel
                                )
                            }
                        }
                    } header: {
                        Text("Triggers")
                    }

                    if isBlocklistActive {
                        Section {
                            HStack(spacing: 12) {
                                Image(systemName: mode == .block ? "lock.fill" : "checkmark.shield.fill")
                                    .foregroundStyle(mode == .block ? Color.orange : style.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(style.activeTitle)
                                        .font(.headline)
                                    Text(mode == .allow && activeBlock?.allowsAdditions == false
                                         ? "You can remove allowed sites now. Sites you add wait until this block ends."
                                         : style.activeDescription)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    if !blocklist.hasContent && !isBlocklistActive {
                        Section("Start from Template") {
                            ForEach(style.presets) { preset in
                                Button {
                                    applyPreset(preset)
                                } label: {
                                    HStack {
                                        Image(systemName: preset.icon)
                                            .foregroundStyle(style.tint)
                                            .frame(width: 24)
                                        VStack(alignment: .leading) {
                                            Text(preset.name)
                                                .foregroundStyle(.primary)
                                            Text("\(preset.domains.count) sites\(preset.subtitle.map { " - \($0)" } ?? "")")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "plus.circle")
                                            .foregroundStyle(style.tint)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Section {
                        ForEach(domains, id: \.self) { domain in
                            HStack {
                                Text(domain)
                                    .font(.system(.body, design: .monospaced))

                                Spacer()

                                if mode == .allow, let activeBlock,
                                   !activeBlock.allowsAdditions && !activeBlock.domains.contains(domain) {
                                    Text("Allowed after this block ends")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                RemoveButton(isLocked: !canDeleteDomain(domain), lockedHelp: style.domainHelp) {
                                    change { $0.domains.removeAll { $0 == domain } }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                TextField("Add domain", text: $newDomain)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(.body, design: .default))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .onSubmit {
                                        addDomain()
                                    }
                                    .onPaste(into: $newDomain) {
                                        if !newDomain.trimmingCharacters(in: .whitespaces).isEmpty {
                                            addDomain()
                                        }
                                    }

                                Button {
                                    addDomain()
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(newDomain.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : style.tint)
                                .disabled(newDomain.trimmingCharacters(in: .whitespaces).isEmpty)
                            }

                            if let domainError, domainError.input == newDomain {
                                Text(domainError.message)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                    } header: {
                        Text("\(style.domainTitle) (\(domains.count))")
                    } footer: {
                        if isBlocklistActive && style.activeDomainFooter != nil {
                            Text(style.activeDomainFooter ?? style.domainFooter)
                                .foregroundStyle(.orange.opacity(0.8))
                        } else {
                            Text(style.domainFooter)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if mode == .block {
                        BlockedContentSections(list: blocklist, activeBlock: activeBlock, deniedBrowsers: deniedBrowsers, onChange: change)
                    }

                    Section {
                        Button(style.deleteLabel, role: .destructive) {
                            isShowingDeleteConfirmation = true
                        }
                        .disabled(isBlocklistActive && activeBlock?.isLocked == true)
                    }
                }
                .formStyle(.grouped)
                .navigationTitle(style.navigationTitle)
                .alert(style.deactivateTitle, isPresented: $isShowingDeactivateConfirmation) {
                    Button("Cancel", role: .cancel) { }
                    Button("Deactivate", role: .destructive) {
                        viewModel.deactivateBlocklist(blocklist)
                    }
                } message: {
                    Text(style.deactivateMessage(blocklist.name))
                }
                .alert(style.deleteTitle, isPresented: $isShowingDeleteConfirmation) {
                    Button("Cancel", role: .cancel) { }
                    Button("Delete", role: .destructive) {
                        viewModel.deleteBlocklist(blocklist)
                    }
                } message: {
                    Text(style.deleteMessage(blocklist))
                }
            } else {
                ContentUnavailableView(
                    style.selectTitle,
                    systemImage: mode == .block ? "list.bullet.rectangle" : "checkmark.shield",
                    description: Text(style.selectDescription)
                )
            }
        }
        .onChange(of: listId) { _, _ in
            loadBlocklistData()
        }
        .onChange(of: blocklist?.name) { _, newName in
            // Another device may have renamed the list.
            if let newName, newName != name.trimmingCharacters(in: .whitespaces), nameError == nil { name = newName }
        }
        .onAppear {
            loadBlocklistData()
            refreshBrowserAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshBrowserAccess()
        }
    }

    private func refreshBrowserAccess() {
        deniedBrowsers = BrowserMonitor.Browser.deniedAndRunning.map(\.rawValue)
    }

    private func loadBlocklistData() {
        if let blocklist {
            name = blocklist.name
            nameError = nil
            newDomain = ""
            domainError = nil
        }
    }

    private func addDomain() {
        let result = DomainParser.paste(newDomain, existing: domains, exampleDomain: style.domainExample)
        newDomain = result.remainingInput
        domainError = result.error.map { ($0, result.remainingInput) }
        if !result.newDomains.isEmpty {
            change { $0.domains += result.newDomains }
        }
    }

    private func saveName() {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        nameError = trimmedName.isEmpty ? "Name cannot be empty. The previous name was kept." : nil
        guard !trimmedName.isEmpty, trimmedName != blocklist?.name else { return }
        change { $0.name = trimmedName }
    }

    private func change(_ edit: (inout BlocklistConfig) -> Void) {
        guard var updated = blocklist else { return }
        edit(&updated)
        viewModel.updateBlocklist(updated)
    }

    private func applyPreset(_ preset: ListPreset) {
        let isUnnamed = name == style.defaultName || name.isEmpty
        change { list in
            if isUnnamed { list.name = preset.name }
            list.domains += preset.domains.filter { !list.domains.contains($0) }
        }
        if isUnnamed { name = preset.name }
    }
}

struct TriggerSummaryRow: View {
    let trigger: TriggerConfig
    let blocklist: BlocklistConfig
    @Bindable var viewModel: WillpowerViewModel

    var body: some View {
        Button {
            navigateToTrigger()
        } label: {
            HStack {
                Image(systemName: trigger.type.icon)
                    .foregroundStyle(trigger.isEnabled ? Color.accentColor : Color.gray)

                VStack(alignment: .leading) {
                    Text(trigger.type.displayName)
                        .font(.subheadline)

                    Text(trigger.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !trigger.isEnabled {
                    Text("Disabled")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    
    private func navigateToTrigger() {
        switch trigger.type {
        case .scheduleBased:
            viewModel.showSchedule(ScheduleSelection(blocklistId: blocklist.id, triggerId: trigger.id))
            
        case .visitCount:
            viewModel.selectedCategory = .triggers
            
        case .timeBased:
            break
        }
    }
}


struct IndependentTriggerSummaryRow: View {
    let trigger: IndependentTrigger
    @Bindable var viewModel: WillpowerViewModel

    var body: some View {
        Button {
            viewModel.showTrigger(trigger.id)
        } label: {
            HStack {
                Image(systemName: "eye.trianglebadge.exclamationmark")
                    .foregroundStyle(trigger.isEnabled ? .orange : .gray)

                VStack(alignment: .leading) {
                    Text(trigger.name)
                        .font(.subheadline)

                    Text(triggerSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !trigger.isEnabled {
                    Text("Disabled")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var triggerSummary: String {
        let visitWord = trigger.maxVisits == 1 ? "visit" : "visits"
        return "After \(trigger.maxVisits) \(visitWord), block for \(formatDuration(trigger.blockDurationSeconds))"
    }
}

#Preview {
    let viewModel = WillpowerViewModel()
    let blocklist = BlocklistConfig(
        name: "Social Media",
        domains: ["twitter.com", "facebook.com", "instagram.com"]
    )
    viewModel.blocklists.append(blocklist)
    viewModel.selectedBlocklistId = blocklist.id

    return ListDetailView(
        viewModel: viewModel,
        listId: blocklist.id,
        mode: .block
    )
}
