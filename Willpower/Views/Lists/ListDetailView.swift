//
//  ListDetailView.swift
//  Willpower
//
//  Created by Ravi Riley on 12/29/25.
//

import SwiftUI
import WillpowerKit


struct ListDetailView: View {
    @Bindable var viewModel: WillpowerViewModel
    let listId: UUID
    let mode: BlocklistMode
    private var style: ListMode { .forMode(mode) }

    @State private var isShowingDeactivateConfirmation = false
    @State private var isShowingDeleteConfirmation = false

    // Inline editing state
    @State private var name: String = ""
    @State private var nameError: String?
    @State private var domains: [String] = []
    @State private var newDomain: String = ""
    /// Error from the last submit and the field text it describes, shown until the field is edited
    @State private var domainError: (message: String, input: String)?

    /// Get the current blocklist from viewModel (always fresh)
    var blocklist: BlocklistConfig? {
        viewModel.blocklists.first { $0.id == listId }
    }

    var activeBlock: ActiveBlock? {
        guard let blocklist else { return nil }
        return viewModel.activeBlock(for: blocklist)
    }

    /// Check if this blocklist has an active (non-expired) block
    var isBlocklistActive: Bool {
        activeBlock != nil
    }

    /// Check if a domain can be deleted (only new domains when active)
    func canDeleteDomain(_ domain: String) -> Bool {
        if mode == .allow || !isBlocklistActive { return true }
        return !(activeBlock?.domains.contains(domain) ?? true)
    }

    /// Independent triggers that target this blocklist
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
                    // Name Section
                    Section("Name") {
                        TextField(style.namePlaceholder, text: $name)
                            .textFieldStyle(.plain)
                            .onChange(of: name) { _, _ in saveIfValid() }
                        if let nameError {
                            Text(nameError).font(.caption).foregroundStyle(.red)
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

                    // Status & Actions Section
                    Section("Status") {
                        if let activeBlock {
                            // Active state UI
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

                            if activeBlock.isLocked {
                                Label {
                                    Text(style.lockedDescription)
                                        .font(.callout)
                                } icon: {
                                    Image(systemName: "info.circle")
                                }
                                .foregroundStyle(.secondary)
                            } else {
                                Button(style.deactivateLabel, role: .destructive) {
                                    isShowingDeactivateConfirmation = true
                                }
                            }
                        } else {
                            // Inactive state UI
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
                                if mode == .block { viewModel.isShowingActivationSheet = true }
                                else { viewModel.isShowingAllowlistActivationSheet = true }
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
                            .disabled(domains.isEmpty)
                        }
                    }

                    // Triggers Section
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
                            // Embedded triggers (schedules, etc.)
                            ForEach(blocklist.triggers) { trigger in
                                TriggerSummaryRow(
                                    trigger: trigger,
                                    blocklist: blocklist,
                                    viewModel: viewModel
                                )
                            }

                            // Independent triggers that target this blocklist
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

                    // Active blocklist warning banner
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

                    // Preset templates (only show when no domains yet)
                    if domains.isEmpty && !isBlocklistActive {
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

                    // Domains Section (editable)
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

                                if canDeleteDomain(domain) {
                                    Button(role: .destructive) {
                                        domains.removeAll { $0 == domain }
                                        saveIfValid()
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .foregroundStyle(.red.opacity(0.8))
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Image(systemName: "lock.fill")
                                        .foregroundStyle(.secondary)
                                        .help(style.domainHelp)
                                }
                            }
                        }

                        // Add new domain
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
                                        // Pasted URLs and lists are added right away, no Enter needed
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

                    // Delete Section
                    Section {
                        Button(style.deleteLabel, role: .destructive) {
                            isShowingDeleteConfirmation = true
                        }
                        .disabled(isBlocklistActive && activeBlock?.isLocked == true)
                    }
                }
                .formStyle(.grouped)
                .navigationTitle(style.navigationTitle)
                .sheet(isPresented: mode == .block ? $viewModel.isShowingActivationSheet : $viewModel.isShowingAllowlistActivationSheet) {
                    ActivationSheet(viewModel: viewModel, listId: listId, mode: mode)
                }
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
        .onAppear {
            loadBlocklistData()
        }
    }

    private func loadBlocklistData() {
        if let blocklist {
            name = blocklist.name
            nameError = nil
            domains = blocklist.domains
            newDomain = ""
            domainError = nil
        }
    }

    /// Add the domain, or pasted list of domains, in the field. Invalid entries stay in the field.
    private func addDomain() {
        let result = DomainParser.paste(newDomain, existing: domains, exampleDomain: style.domainExample)
        domains.append(contentsOf: result.newDomains)
        newDomain = result.remainingInput
        domainError = result.error.map { ($0, result.remainingInput) }
        if !result.newDomains.isEmpty {
            saveIfValid()
        }
    }

    private func saveIfValid() {
        guard var updated = blocklist else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespaces)

        nameError = trimmedName.isEmpty ? "Name cannot be empty. The previous name was kept." : nil
        if !trimmedName.isEmpty { updated.name = trimmedName }
        updated.domains = domains
        viewModel.updateBlocklist(updated)
    }

    private func applyPreset(_ preset: ListPreset) {
        // Set name from preset if still default
        if name == style.defaultName || name.isEmpty {
            name = preset.name
        }
        // Add all preset domains (avoiding duplicates)
        for domain in preset.domains {
            if !domains.contains(domain) {
                domains.append(domain)
            }
        }
        saveIfValid()
    }
}

// MARK: - Trigger Summary Row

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
            // Navigate to Schedules and open editor for this schedule
            viewModel.pendingScheduleToEdit = (blocklist: blocklist, trigger: trigger)
            viewModel.selectedCategory = .schedules
            
        case .visitCount:
            // Navigate to Triggers page
            // Note: blocklist visit-count triggers are different from independent triggers
            // Just navigate to the page for now
            viewModel.selectedCategory = .triggers
            
        case .timeBased:
            // Time-based triggers are typically one-off activations, not persistent configs
            // No specific navigation needed
            break
        }
    }
}

// MARK: - TriggerType Extensions

extension TriggerType {
    var icon: String {
        switch self {
        case .timeBased: return "clock"
        case .scheduleBased: return "calendar.badge.clock"
        case .visitCount: return "eye"
        }
    }

    var displayName: String {
        switch self {
        case .timeBased: return "Time-Based"
        case .scheduleBased: return "Scheduled"
        case .visitCount: return "Visit Count"
        }
    }
}

// MARK: - TriggerConfig Summary

extension TriggerConfig {
    var summary: String {
        switch type {
        case .timeBased:
            if let tb = timeBased {
                if let duration = tb.durationSeconds {
                    return formatDuration(duration)
                } else if let endTime = tb.endTime {
                    return "Until \(endTime.formatted(date: .omitted, time: .shortened))"
                }
            }
            return "Not configured"

        case .scheduleBased:
            if let sb = scheduleBased, let window = sb.windows.first {
                return "\(window.timeRangeDescription) \(window.weekdaysDescription)"
            }
            return "Not configured"

        case .visitCount:
            if let vc = visitCount {
                let visitWord = vc.maxVisits == 1 ? "visit" : "visits"
                return "After \(vc.maxVisits) \(visitWord), block for \(formatDuration(vc.blockDurationSeconds))"
            }
            return "Not configured"
        }
    }
}

// MARK: - Independent Trigger Summary Row

struct IndependentTriggerSummaryRow: View {
    let trigger: IndependentTrigger
    @Bindable var viewModel: WillpowerViewModel

    var body: some View {
        Button {
            // Navigate to Triggers page and open editor for this trigger
            viewModel.pendingTriggerToEdit = trigger
            viewModel.selectedCategory = .triggers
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
