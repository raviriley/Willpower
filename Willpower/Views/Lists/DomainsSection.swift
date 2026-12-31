import SwiftUI
import WillpowerKit

/// What is typed in a list editor but not on the list yet.
struct ListEntry {
    var domain = ""
    var keyword = ""
    private(set) var domainError: (message: String, input: String)?
    private(set) var keywordError: String?

    var isDomainBlank: Bool { domain.trimmingCharacters(in: .whitespaces).isEmpty }
    var isKeywordBlank: Bool { keyword.trimmingCharacters(in: .whitespaces).isEmpty }
    var isEmpty: Bool { isDomainBlank && isKeywordBlank }
    var typed: [String] { [domain, keyword] }

    mutating func addDomains(to list: inout BlocklistConfig) {
        let result = DomainParser.paste(domain, existing: list.domains, exampleDomain: ListMode.forMode(list.mode).domainExample)
        domain = result.remainingInput
        domainError = result.error.map { ($0, result.remainingInput) }
        list.domains += result.newDomains
    }

    mutating func addKeywords(to list: inout BlocklistConfig) {
        guard !isKeywordBlank else { return }
        let added = KeywordParser.keywords(in: keyword, existing: list.keywords)
        guard !added.isEmpty else {
            keywordError = "Use a new keyword of at least \(TabRules.minimumKeywordLength) characters."
            return
        }
        keywordError = nil
        keyword = ""
        list.keywords += added
    }

    /// Adds what is still typed, for a user who goes on without pressing Return first. Returns the problem if something can't be added.
    mutating func add(to list: inout BlocklistConfig) -> String? {
        if !isDomainBlank { addDomains(to: &list) }
        if !isDomainBlank { return "\"\(domain)\" is not on the list. \(domainError?.message ?? "")" }
        addKeywords(to: &list)
        return isKeywordBlank ? nil : "\"\(keyword)\" is not on the list. \(keywordError ?? "")"
    }
}

/// The domains of a list being edited, with the field to add more.
struct DomainsSection: View {
    @Binding var list: BlocklistConfig
    @Binding var entry: ListEntry
    var activeBlock: ActiveBlock?

    private var style: ListMode { .forMode(list.mode) }

    var body: some View {
        Section {
            ForEach(list.domains, id: \.self) { domain in
                HStack {
                    Text(domain)
                        .font(.system(.body, design: .monospaced))

                    Spacer()

                    if list.mode == .allow, let activeBlock,
                       !activeBlock.allowsAdditions && !activeBlock.domains.contains(domain) {
                        Text("Allowed after this block ends")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    RemoveButton(isLocked: list.mode == .block && activeBlock?.domains.contains(domain) == true, lockedHelp: style.domainHelp) {
                        list.domains.removeAll { $0 == domain }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    TextField("Add website", text: $entry.domain)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1)
                        .onSubmit(addDomain)
                        .onPaste(into: $entry.domain) {
                            if !entry.isDomainBlank { addDomain() }
                        }

                    Button("Add website", systemImage: "plus.circle.fill", action: addDomain)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(entry.isDomainBlank ? Color.secondary : style.tint)
                        .disabled(entry.isDomainBlank)
                }

                if let domainError = entry.domainError, domainError.input == entry.domain {
                    Text(domainError.message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text("\(style.domainTitle) (\(list.domains.count))")
        } footer: {
            if activeBlock != nil, let footer = style.activeDomainFooter {
                Text(footer)
                    .foregroundStyle(.orange.opacity(0.8))
            } else {
                Text(style.domainFooter)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func addDomain() { entry.addDomains(to: &list) }
}
