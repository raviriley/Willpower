import SwiftUI
import WillpowerKit

/// The domains of a list, with the field to add more. `onChange` saves an edit or keeps it in a draft.
struct DomainsSection: View {
    let list: BlocklistConfig
    var activeBlock: ActiveBlock?
    let onChange: ((inout BlocklistConfig) -> Void) -> Void

    @State private var newDomain = ""
    @State private var domainError: (message: String, input: String)?

    private var style: ListMode { .forMode(list.mode) }
    private var isBlank: Bool { newDomain.trimmingCharacters(in: .whitespaces).isEmpty }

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
                        onChange { $0.domains.removeAll { $0 == domain } }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    TextField("Add website", text: $newDomain)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1)
                        .onSubmit(addDomain)
                        .onPaste(into: $newDomain) {
                            if !isBlank { addDomain() }
                        }

                    Button("Add website", systemImage: "plus.circle.fill", action: addDomain)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(isBlank ? Color.secondary : style.tint)
                        .disabled(isBlank)
                }

                if let domainError, domainError.input == newDomain {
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

    private func addDomain() {
        let result = DomainParser.paste(newDomain, existing: list.domains, exampleDomain: style.domainExample)
        newDomain = result.remainingInput
        domainError = result.error.map { ($0, result.remainingInput) }
        if !result.newDomains.isEmpty { onChange { $0.domains += result.newDomains } }
    }
}
