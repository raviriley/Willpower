import SwiftUI
import AppKit
import WillpowerKit

struct TriggerDetailView: View {
    @Bindable var viewModel: WillpowerViewModel

    @State private var triggerName: String = ""
    @State private var nameError: String?
    @State private var patternsError: String?
    @State private var urlPatterns: [URLPattern] = []
    @State private var maxVisits: Int = 5
    @State private var blockDurationMinutes: Int = 60

    @State private var newPattern: String = ""
    @State private var newPatternIsRegex: Bool = false
    @State private var newPatternDomain: String = ""
    @State private var newPatternBlockAction: BlockAction = .blockDomain
    @State private var patternValidationError: String?

    @State private var isShowingDeleteConfirmation = false
    @State private var deniedBrowsers: [BrowserMonitor.Browser] = []

    var trigger: IndependentTrigger? {
        viewModel.selectedTrigger
    }

    var isTriggerActive: Bool {
        guard let trigger else { return false }
        return !viewModel.activeBlocks(for: trigger).isEmpty
    }

    var totalVisits: Int {
        guard let trigger else { return 0 }
        return trigger.urlPatterns.reduce(0) { sum, pattern in
            if let record = viewModel.visitRecords.first(where: { $0.patternId == pattern.id }) {
                return sum + record.visitCount
            }
            return sum
        }
    }

    var domainsToBlock: [String] {
        var seen = Set<String>()
        return urlPatterns.compactMap { pattern -> String? in
            guard case .blockDomain = pattern.blockAction else { return nil }
            return seen.insert(pattern.associatedDomain).inserted ? pattern.associatedDomain : nil
        }
    }

    var blocklistsToActivate: [(id: UUID, name: String)] {
        var seen = Set<UUID>()
        return urlPatterns.compactMap { pattern -> (id: UUID, name: String)? in
            guard case .activateBlocklist(let blocklistId) = pattern.blockAction,
                  seen.insert(blocklistId).inserted,
                  let blocklist = viewModel.blocklists.first(where: { $0.id == blocklistId })
            else { return nil }
            return (id: blocklist.id, name: blocklist.name)
        }
    }

    var globalResetTimeFormatted: String {
        let date = Calendar.current.date(
            bySettingHour: viewModel.dailyResetHour,
            minute: viewModel.dailyResetMinute,
            second: 0,
            of: Date()
        ) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    var formattedDuration: String {
        formatDuration(blockDurationMinutes * 60)
    }

    var substringPatterns: [String] {
        urlPatterns.filter { !$0.isRegex }.map(\.pattern)
    }

    var regexPatterns: [String] {
        urlPatterns.filter { $0.isRegex }.map(\.pattern)
    }

    var body: some View {
        Group {
            if trigger != nil {
                Form {
                    if let trigger, let change = viewModel.pendingChange(forTrigger: trigger.id) {
                        Section {
                            PendingChangeRow(title: "Your change to this trigger", change: change) { viewModel.undo(change) }
                        } footer: {
                            Text("Until then, the old limits stay on.")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section("Trigger Name") {
                        TextField("", text: $triggerName, prompt: Text("Limit Doomscrolling"))
                        if let nameError { Text(nameError).font(.caption).foregroundStyle(.red) }
                    }

                    Section("Status") {
                        if !deniedBrowsers.isEmpty {
                            HStack {
                                Text("Willpower can't see \(deniedBrowsers.map(\.rawValue).joined(separator: ", ")) tabs. Visits there don't count.")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                Spacer()
                                Button("Settings") {
                                    viewModel.selectedCategory = .settings
                                }
                                .buttonStyle(.link)
                            }
                        }
                        HStack {
                            Text("Visit Count")
                            Spacer()
                            Text("\(totalVisits)/\(maxVisits)")
                                .foregroundStyle(visitCountColor(current: totalVisits, max: maxVisits))
                        }

                        if isTriggerActive {
                            HStack(spacing: 12) {
                                Image(systemName: "eye.trianglebadge.exclamationmark.fill")
                                    .foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Trigger is Active")
                                        .font(.headline)
                                    Text("This trigger has been activated. Changes will take effect after the block expires.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section("Trigger Settings") {
                        Stepper("Max Visits: \(maxVisits)", value: $maxVisits, in: 1...100)

                        Picker("Block Duration", selection: $blockDurationMinutes) {
                            Text("15 minutes").tag(15)
                            Text("30 minutes").tag(30)
                            Text("1 hour").tag(60)
                            Text("2 hours").tag(120)
                            Text("4 hours").tag(240)
                            Text("8 hours").tag(480)
                            Text("24 hours").tag(1440)
                        }
                    }

                    Section("URL Patterns to Monitor") {
                        if let patternsError { Text(patternsError).font(.caption).foregroundStyle(.red) }
                        ForEach(urlPatterns) { pattern in
                            HStack(alignment: .center) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(pattern.pattern)
                                            .font(.system(.body, design: .monospaced))
                                        if pattern.isRegex {
                                            Text("regex")
                                                .font(.caption2)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.secondary.opacity(0.2))
                                                .clipShape(Capsule())
                                        }
                                    }
                                    Text(compactBlockActionDescription(for: pattern))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    urlPatterns.removeAll { $0.id == pattern.id }
                                    saveIfValid()
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.red.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 2)
                        }

                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Pattern")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 8) {
                                    TextField("", text: $newPattern, prompt: Text(newPatternIsRegex ? "(?:twitter\\.com|x\\.com)/[^/]+/status/\\d+" : "youtube.com/shorts"))
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(.body, design: .monospaced))
                                        .onSubmit { addPattern() }
                                        .onChange(of: newPattern) { _, _ in
                                            patternValidationError = nil
                                        }

                                    Button {
                                        addPattern()
                                    } label: {
                                        Image(systemName: "plus.circle.fill")
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(newPattern.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : Color.blue)
                                    .disabled(newPattern.trimmingCharacters(in: .whitespaces).isEmpty)
                                }
                            }

                            Toggle(isOn: $newPatternIsRegex) {
                                Text("Use Regex")
                            }
                            .toggleStyle(.checkbox)

                            if newPatternIsRegex {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Website to block")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    TextField("", text: $newPatternDomain, prompt: Text("twitter.com"))
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(.body, design: .monospaced))
                                }
                            }

                            if let error = patternValidationError {
                                Text(error)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }

                            Picker("When triggered", selection: $newPatternBlockAction) {
                                Text("Block website").tag(BlockAction.blockDomain)
                                ForEach(viewModel.blocklists) { blocklist in
                                    Text("Activate \(blocklist.mode == .block ? "blocklist" : "allowlist"): \(blocklist.name)").tag(BlockAction.activateBlocklist(blocklistId: blocklist.id))
                                }
                            }
                            .pickerStyle(.menu)
                        }
                    }

                    Section("How It Works") {
                        VStack(alignment: .leading, spacing: 12) {
                            if !urlPatterns.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    let timesText = "\(maxVisits) time\(maxVisits == 1 ? "" : "s")"
                                    Text("When you visit a URL \(timesText) that \(substringPatterns.isEmpty ? "matches regex:" : "contains:")")

                                    if !substringPatterns.isEmpty {
                                        VStack(alignment: .leading, spacing: 4) {
                                            ForEach(substringPatterns, id: \.self) { pattern in
                                                Text(pattern)
                                                    .font(.system(.callout, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }

                                    if !regexPatterns.isEmpty {
                                        VStack(alignment: .leading, spacing: 4) {
                                            if !substringPatterns.isEmpty {
                                                Text("or matches regex:")
                                            }
                                            ForEach(regexPatterns, id: \.self) { pattern in
                                                Text(pattern)
                                                    .font(.system(.callout, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                }

                                if !domainsToBlock.isEmpty || !blocklistsToActivate.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if !domainsToBlock.isEmpty {
                                            Text("then \(pluralize("website", "websites", count: domainsToBlock.count)) blocked for \(formattedDuration):")
                                            ForEach(domainsToBlock, id: \.self) { domain in
                                                DomainRow(domain: domain)
                                            }
                                        }

                                        if !blocklistsToActivate.isEmpty {
                                            let prefix = domainsToBlock.isEmpty ? "then" : "and"
                                            Text("\(prefix) \(pluralize("blocklist", "blocklists", count: blocklistsToActivate.count)) activated for \(formattedDuration):")
                                                .padding(.top, domainsToBlock.isEmpty ? 0 : 4)
                                            ForEach(blocklistsToActivate, id: \.id) { item in
                                                blocklistRow(item.name)
                                            }
                                        }
                                    }
                                } else {
                                    Text("No block actions configured yet.")
                                        .font(.callout)
                                        .foregroundStyle(.tertiary)
                                }

                                Text("Visit count resets daily at \(globalResetTimeFormatted).")
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Add URL patterns above to start monitoring.")
                                    .font(.callout)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }

                    Section {
                        Button("Delete Trigger", role: .destructive) {
                            isShowingDeleteConfirmation = true
                        }
                    }
                }
                .formStyle(.grouped)
                .navigationTitle("Trigger")
                .onChange(of: triggerName) { _, _ in saveIfValid() }
                .onChange(of: maxVisits) { _, _ in saveIfValid() }
                .onChange(of: blockDurationMinutes) { _, _ in saveIfValid() }
                .alert("Delete Trigger?", isPresented: $isShowingDeleteConfirmation) {
                    Button("Cancel", role: .cancel) { }
                    Button("Delete", role: .destructive) {
                        deleteTrigger()
                    }
                } message: {
                    Text("Are you sure you want to delete this trigger? This will also delete all visit history. \(deletionNote(commitmentDelay: viewModel.commitmentDelay))")
                }
            } else {
                ContentUnavailableView(
                    "Select a Trigger",
                    systemImage: "eye.trianglebadge.exclamationmark",
                    description: Text("Choose a trigger to view or edit")
                )
            }
        }
        .onChange(of: viewModel.selectedTriggerId) { _, _ in
            loadTriggerData()
        }
        .onChange(of: trigger) { _, _ in
            // Another device may have changed the trigger. A half-typed name must survive that.
            guard let trigger, nameError == nil, patternsError == nil else { return }
            if triggerName.trimmingCharacters(in: .whitespaces) != trigger.name { triggerName = trigger.name }
            if urlPatterns != trigger.urlPatterns { urlPatterns = trigger.urlPatterns }
            if maxVisits != trigger.maxVisits { maxVisits = trigger.maxVisits }
            if blockDurationMinutes != trigger.blockDurationSeconds / 60 { blockDurationMinutes = trigger.blockDurationSeconds / 60 }
        }
        .onAppear {
            loadTriggerData()
            refreshBrowserAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshBrowserAccess()
        }
    }

    private func refreshBrowserAccess() {
        Task { deniedBrowsers = await BrowserMonitor.Browser.deniedAndRunning() }
    }

    private func loadTriggerData() {
        if let trigger {
            triggerName = trigger.name
            nameError = nil
            patternsError = nil
            urlPatterns = trigger.urlPatterns
            maxVisits = trigger.maxVisits
            blockDurationMinutes = trigger.blockDurationSeconds / 60
            newPattern = ""
            newPatternIsRegex = false
            newPatternBlockAction = .blockDomain
            patternValidationError = nil
        }
    }

    private func addPattern() {
        let patternString: String
        let domain: String
        if newPatternIsRegex {
            patternString = newPattern.trimmingCharacters(in: .whitespaces)
            guard !patternString.isEmpty else {
                patternValidationError = "Please enter a URL pattern"
                return
            }
            do {
                _ = try NSRegularExpression(pattern: patternString, options: .caseInsensitive)
            } catch {
                patternValidationError = "Invalid regular expression: \(error.localizedDescription)"
                return
            }
            switch DomainParser.domain(newPatternDomain) {
            case .success(let parsed): domain = parsed
            case .failure(.empty):
                patternValidationError = "Please enter the website to block"
                return
            case .failure(let error):
                patternValidationError = error.message()
                return
            }
        } else {
            switch DomainParser.urlPattern(newPattern) {
            case .success(let parsed):
                patternString = parsed.pattern
                domain = parsed.domain
            case .failure(let error):
                patternValidationError = error.message(example: "youtube.com/shorts", pattern: true)
                return
            }
        }

        if urlPatterns.contains(where: { $0.pattern == patternString }) {
            patternValidationError = "This pattern is already in the list"
            newPattern = ""
            return
        }

        let pattern = URLPattern(
            pattern: patternString,
            isRegex: newPatternIsRegex,
            associatedDomain: domain,
            blockAction: newPatternBlockAction
        )
        urlPatterns.append(pattern)
        newPattern = ""
        newPatternIsRegex = false
        newPatternDomain = ""
        newPatternBlockAction = .blockDomain
        patternValidationError = nil
        saveIfValid()
    }

    private func saveIfValid() {
        guard let existingTrigger = trigger else { return }

        let name = triggerName.trimmingCharacters(in: .whitespaces)
        nameError = name.isEmpty ? "Name cannot be empty. The previous name was kept." : nil
        patternsError = urlPatterns.isEmpty ? "Add a URL pattern. The previous patterns were kept." : nil

        var updated = existingTrigger
        if !name.isEmpty { updated.name = name }
        if !urlPatterns.isEmpty { updated.urlPatterns = urlPatterns }
        updated.maxVisits = maxVisits
        updated.blockDurationSeconds = blockDurationMinutes * 60
        guard updated != existingTrigger else { return }

        viewModel.updateIndependentTrigger(updated)
    }

    private func deleteTrigger() {
        guard let trigger else { return }
        viewModel.deleteIndependentTrigger(trigger)
        viewModel.selectedTriggerId = nil
    }

    private func compactBlockActionDescription(for pattern: URLPattern) -> String {
        switch pattern.blockAction {
        case .blockDomain:
            return "→ blocks \(pattern.associatedDomain)"
        case .activateBlocklist(let blocklistId):
            if let blocklist = viewModel.blocklists.first(where: { $0.id == blocklistId }) {
                return "→ activates \(blocklist.name)"
            }
            return "→ activates blocklist"
        }
    }

    @ViewBuilder
    private func blocklistRow(_ name: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "list.bullet")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Text(name)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func pluralize(_ singular: String, _ plural: String, count: Int) -> String {
        count == 1 ? "this \(singular) is" : "these \(plural) are"
    }

}

#Preview {
    TriggerDetailView(viewModel: WillpowerViewModel())
}
