import SwiftUI
import WillpowerKit

/// Sets up a new trigger or edits a saved one.
struct TriggerEditorSheet: View {
    let viewModel: WillpowerViewModel
    let title: String
    let onSave: (EditDraft<IndependentTrigger>) -> Void

    @State private var draft: EditDraft<IndependentTrigger>
    @State private var newPattern = ""
    @State private var newPatternIsRegex = false
    @State private var newPatternDomain = ""
    @State private var newPatternBlockAction: BlockAction = .blockDomain
    @State private var patternError: String?
    @State private var isPatternLeft = false

    init(viewModel: WillpowerViewModel, title: String, trigger: IndependentTrigger, onSave: @escaping (EditDraft<IndependentTrigger>) -> Void) {
        self.viewModel = viewModel
        self.title = title
        self.onSave = onSave
        _draft = State(initialValue: EditDraft(trigger))
    }

    private var trigger: IndependentTrigger { draft.edited }
    private var name: String { trigger.name.trimmingCharacters(in: .whitespaces) }
    private var isPatternBlank: Bool { newPattern.trimmingCharacters(in: .whitespaces).isEmpty }

    private var notices: [EditorNotice] {
        var notices: [EditorNotice] = []
        if isPatternLeft, let patternError { notices.append(.error("\"\(newPattern)\" was not added. \(patternError)")) }
        let visits = viewModel.visitCount(of: trigger)
        if draft.hasChanges, trigger.isEnabled, visits >= trigger.maxVisits {
            notices.append(.warning("You have \(counted(visits, "visit")) today. If you save, a locked block starts right away."))
        }
        return notices
    }

    var body: some View {
        EditorSheet(title: title, hasChanges: draft.hasChanges || !isPatternBlank,
                    canSave: !name.isEmpty && !(trigger.urlPatterns.isEmpty && isPatternBlank), notices: notices, onSave: save) {
            Section("Trigger Name") {
                TextField("", text: $draft.edited.name, prompt: Text("Limit Doomscrolling"))
            }

            Section("Trigger Settings") {
                Stepper("Max Visits: \(trigger.maxVisits)", value: $draft.edited.maxVisits, in: 1...100)

                Picker("Block Duration", selection: $draft.edited.blockDurationSeconds) {
                    Text("15 minutes").tag(900)
                    Text("30 minutes").tag(1_800)
                    Text("1 hour").tag(3_600)
                    Text("2 hours").tag(7_200)
                    Text("4 hours").tag(14_400)
                    Text("8 hours").tag(28_800)
                    Text("24 hours").tag(86_400)
                }
            }

            Section("URL Patterns to Monitor") {
                ForEach(trigger.urlPatterns) { pattern in
                    HStack {
                        URLPatternRow(pattern: pattern, viewModel: viewModel)
                        Spacer()
                        RemoveButton(isLocked: false) { draft.edited.urlPatterns.removeAll { $0.id == pattern.id } }
                    }
                }
                newPatternFields
            }

            TriggerExplanation(trigger: trigger, viewModel: viewModel)
        }
    }

    private var newPatternFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pattern")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("", text: $newPattern, prompt: Text(newPatternIsRegex ? "(?:twitter\\.com|x\\.com)/[^/]+/status/\\d+" : "youtube.com/shorts"))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit(addPattern)
                        .onChange(of: newPattern) {
                            patternError = nil
                            isPatternLeft = false
                        }

                    Button("Add pattern", systemImage: "plus.circle.fill", action: addPattern)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(isPatternBlank ? Color.secondary : Color.accentColor)
                        .disabled(isPatternBlank)
                }
            }

            Toggle("Use Regex", isOn: $newPatternIsRegex)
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

            if let patternError {
                Text(patternError)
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

    private func save() -> Bool {
        // Adds what is still typed, for a user who clicks Save without pressing Return first.
        if !isPatternBlank { addPattern() }
        guard isPatternBlank else {
            isPatternLeft = true
            return false
        }
        draft.edited.name = name
        onSave(draft)
        return true
    }

    private func addPattern() {
        let patternString: String
        let domain: String
        if newPatternIsRegex {
            patternString = newPattern.trimmingCharacters(in: .whitespaces)
            guard !patternString.isEmpty else {
                patternError = "Please enter a URL pattern"
                return
            }
            do {
                _ = try NSRegularExpression(pattern: patternString, options: .caseInsensitive)
            } catch {
                patternError = "Invalid regular expression: \(error.localizedDescription)"
                return
            }
            switch DomainParser.domain(newPatternDomain) {
            case .success(let parsed): domain = parsed
            case .failure(.empty):
                patternError = "Please enter the website to block"
                return
            case .failure(let error):
                patternError = error.message()
                return
            }
        } else {
            switch DomainParser.urlPattern(newPattern) {
            case .success(let parsed):
                patternString = parsed.pattern
                domain = parsed.domain
            case .failure(let error):
                patternError = error.message(example: "youtube.com/shorts", pattern: true)
                return
            }
        }

        guard !trigger.urlPatterns.contains(where: { $0.pattern == patternString }) else {
            patternError = "This pattern is already in the list"
            return
        }

        draft.edited.urlPatterns.append(URLPattern(
            pattern: patternString,
            isRegex: newPatternIsRegex,
            associatedDomain: domain,
            blockAction: newPatternBlockAction
        ))
        newPattern = ""
        newPatternIsRegex = false
        newPatternDomain = ""
        newPatternBlockAction = .blockDomain
        patternError = nil
    }
}
