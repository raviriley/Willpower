import Foundation
import Testing
@testable import WillpowerKit

private enum PreMigrationOracle {
    static func domain(_ input: String) -> String {
        var cleaned = input.lowercased().trimmingCharacters(in: .whitespaces)
        if cleaned.hasPrefix("http://") { cleaned = String(cleaned.dropFirst(7)) }
        if cleaned.hasPrefix("https://") { cleaned = String(cleaned.dropFirst(8)) }
        if cleaned.hasPrefix("www.") { cleaned = String(cleaned.dropFirst(4)) }
        if let slash = cleaned.firstIndex(of: "/") { cleaned = String(cleaned[..<slash]) }
        return cleaned
    }

    static func pattern(_ input: String) -> String {
        var cleaned = input.lowercased().trimmingCharacters(in: .whitespaces)
        if cleaned.hasPrefix("http://") { cleaned = String(cleaned.dropFirst(7)) }
        if cleaned.hasPrefix("https://") { cleaned = String(cleaned.dropFirst(8)) }
        if cleaned.hasPrefix("www.") { cleaned = String(cleaned.dropFirst(4)) }
        return cleaned
    }

    static func extracted(_ pattern: String) -> String {
        var domain = pattern.lowercased()
        if domain.hasPrefix("http://") { domain = String(domain.dropFirst(7)) }
        if domain.hasPrefix("https://") { domain = String(domain.dropFirst(8)) }
        if domain.hasPrefix("www.") { domain = String(domain.dropFirst(4)) }
        if let slash = domain.firstIndex(of: "/") { domain = String(domain[..<slash]) }
        return domain
    }

    static func validation(_ domain: String, example: String) -> String? {
        if !domain.contains(".") { return "Enter a website like \(example)." }
        let validCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-."))
        if domain.unicodeScalars.contains(where: { !validCharacters.contains($0) }) { return "A website can only have letters, numbers, dots, and hyphens." }
        if domain.contains("..") { return "A website can't have two dots in a row." }
        if domain.hasPrefix(".") || domain.hasSuffix(".") { return "A website can't start or end with a dot." }
        if domain.hasPrefix("-") || domain.hasSuffix("-") { return "A website can't start or end with a hyphen." }
        if let lastDot = domain.lastIndex(of: "."), domain[domain.index(after: lastDot)...].count < 2 { return "The part after the last dot is too short." }
        return nil
    }

    static func patternValidation(_ pattern: String) -> String? {
        if pattern.contains(" ") { return "A URL pattern can't have spaces." }
        let domain = String(pattern.prefix(while: { $0 != "/" }))
        return validation(domain, example: "youtube.com/shorts")
            .map { $0 == "Enter a website like youtube.com/shorts." ? "Enter a URL pattern like youtube.com/shorts." : $0 }
    }

    static func hosts(_ domains: [String]) -> [String] {
        domains.compactMap { input in
            var cleaned = input.lowercased().trimmingCharacters(in: .whitespaces)
            if cleaned.hasPrefix("http://") { cleaned = String(cleaned.dropFirst(7)) }
            else if cleaned.hasPrefix("https://") { cleaned = String(cleaned.dropFirst(8)) }
            if let slash = cleaned.firstIndex(of: "/") { cleaned = String(cleaned[..<slash]) }
            let base = cleaned.hasPrefix("www.") ? String(cleaned.dropFirst(4)) : cleaned
            return base.isEmpty ? nil : base
        }
    }

    static func paste(_ input: String, existing: [String] = []) -> (new: [String], remaining: String, error: String?) {
        let hosts = input
            .replacingOccurrences(of: "https?://", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "[/?#][^\\s\"']*", with: "", options: .regularExpression)
        let separators = CharacterSet(charactersIn: ",;\"'").union(.whitespacesAndNewlines)
        let entries = hosts.components(separatedBy: separators).map(domain).filter { !$0.isEmpty }
        guard !entries.isEmpty else { return ([], input, "Enter a website.") }
        var seen = Set(existing), added: [String] = [], rejected: [String] = []
        var error: String?
        for entry in entries where seen.insert(entry).inserted {
            if let reason = validation(entry, example: "example.com") {
                rejected.append(entry)
                if rejected.count == 1 { error = reason }
            } else { added.append(entry) }
        }
        if rejected.count > 1 { error = "\(rejected.count) entries aren't websites." }
        else if rejected.isEmpty && added.isEmpty {
            error = entries.count == 1 ? "This website is already on the list." : "These websites are already on the list."
        }
        return (added, added.isEmpty ? input : rejected.joined(separator: ", "), error)
    }
}

struct DomainParserTests {
    static let corpus = [
        "example.com", "EXAMPLE.COM", " www.Example.COM ", "http://example.com", "https://www.example.com/path",
        "HTTP://WWW.EXAMPLE.COM/Path", "example.com/path", "example.com/path/next", "example.com:8080", "example.com?query=1",
        "example.com#fragment", "example.com/hello?x=1", "example.com.", ".example.com", "example..com",
        "-example.com", "example-.com", "ex-ample.com", "example.c", "example.co",
        "localhost", "", " ", "\nexample.com\n", "example.com\t",
        "127.0.0.1", "::1", "[::1]", "http://127.0.0.1/a", "foo_bar.com",
        "foo bar.com", "foo@bar.com", "éxample.com", "例子.测试", "a.b",
        "www.", "https://", "http://www.", "ftp://example.com", "https://example.com:443/path",
        "a.com,b.com", "a.com b.com", "a.com\nb.com", "https://a.com/a,b.com", "youtube.com/shorts",
        "https://www.youtube.com/shorts", "reddit.com/r/all?sort=new", "a.com; b.com", "'a.com' \"b.com\"",
        "a.com, invalid, b.com", "a.com\ninvalid\nb.com", "a.com a.com", "a.com /path b.com"
    ]

    @Test func characterizePreviousBehavior() {
        #expect(Self.corpus.count >= 40)
        for input in Self.corpus {
            let domain = PreMigrationOracle.domain(input)
            let pattern = PreMigrationOracle.pattern(input)
            let extracted = PreMigrationOracle.extracted(pattern)
            let domainError = PreMigrationOracle.validation(domain, example: "example.com")
            let patternError = PreMigrationOracle.patternValidation(pattern)
            let hosts = PreMigrationOracle.hosts([input])
            let pasted = PreMigrationOracle.paste(input)
            #expect(extracted == PreMigrationOracle.domain(pattern), "\(input)")
            #expect(hosts == (domain.isEmpty ? [] : [domain]), "\(input)")
            #expect(!pattern.isEmpty || patternError != nil || input.isEmpty, "\(input)")
            #expect(domainError == nil || !domain.isEmpty || !pasted.new.isEmpty || pasted.error != nil, "\(input)")
        }
        #expect(PreMigrationOracle.domain("https://www.Example.COM/path") == "example.com")
        #expect(PreMigrationOracle.pattern("https://www.Example.COM/path") == "example.com/path")
        #expect(PreMigrationOracle.validation("example..com", example: "example.com") == "A website can't have two dots in a row.")
        #expect(PreMigrationOracle.paste("a.com, invalid\nb.com").new == ["a.com", "b.com"])
    }
}

extension DomainParserTests {
    @Test func parserMatchesRecordedCorpus() {
        for input in Self.corpus {
            let oldDomain = PreMigrationOracle.domain(input)
            let expectedDomainError = oldDomain.isEmpty ? DomainParseError.empty.message() : PreMigrationOracle.validation(oldDomain, example: "example.com")
            switch DomainParser.domain(input) {
            case .success(let value):
                #expect(expectedDomainError == nil, "\(input)")
                #expect(value == oldDomain, "\(input)")
            case .failure(let error):
                #expect(error.message() == expectedDomainError, "\(input)")
            }

            let oldPattern = PreMigrationOracle.pattern(input)
            let expectedPatternError = oldPattern.isEmpty ? "Enter a URL pattern." : PreMigrationOracle.patternValidation(oldPattern)
            switch DomainParser.urlPattern(input) {
            case .success(let value):
                #expect(expectedPatternError == nil, "\(input)")
                #expect(value.pattern == oldPattern, "\(input)")
                #expect(value.domain == PreMigrationOracle.extracted(oldPattern), "\(input)")
            case .failure(let error):
                #expect(error.message(example: "youtube.com/shorts", pattern: true) == expectedPatternError, "\(input)")
            }

            #expect(DomainParser.legacyDomain(input).map { [$0] } ?? [] == PreMigrationOracle.hosts([input]), "\(input)")
            let oldPaste = PreMigrationOracle.paste(input)
            let newPaste = DomainParser.paste(input, existing: [], exampleDomain: "example.com")
            #expect(newPaste.newDomains == oldPaste.new, "\(input)")
            #expect(newPaste.remainingInput == oldPaste.remaining, "\(input)")
            #expect(newPaste.error == oldPaste.error, "\(input)")
        }
    }
}

extension DomainParserTests {
    @Test func hostNameAcceptsPlainHosts() {
        for input in ["example.com\nother.example", "-fexample.com", "some site.example", "site#name.example"] {
            #expect(DomainParser.hostName(input) == nil)
        }
        #expect(DomainParser.hostName("example.com") == "example.com")
        #expect(DomainParser.hostName("my_site.example") == "my_site.example")
        #expect(DomainParser.hostName("bücher.de") == "bücher.de")
        #expect(DomainParser.hostName("https://www.Example.COM/path") == "example.com")
        #expect(DomainParser.hostName("www.-example.com", normalize: false) == "www.-example.com")
        #expect(DomainParser.hostName("example.com/path", normalize: false) == nil)
    }

    @Test func enforcementTargetsKeepPlainHosts() {
        let now = Date()
        let blocked = ActiveBlock(blocklistId: UUID(), domains: ["example.com", "bad\nsite.example", "my_site.example"], mode: .block, expiresAt: nil, reason: .manualActivation)
        let allowed = ActiveBlock(blocklistId: UUID(), domains: ["safe.example", "-bad.example"], mode: .allow, expiresAt: nil, reason: .manualActivation)
        let targets = DaemonCore.enforcementTargets(for: WillpowerState(activeBlocks: [blocked, allowed]), now: now)
        #expect(targets.blockedDomains == ["example.com", "my_site.example"])
        #expect(targets.allowedDomains == ["safe.example"])
    }
}
