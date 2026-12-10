//
//  DomainUtilities.swift
//  Willpower
//
//  Shared domain/URL cleaning utilities used across multiple views.
//

import Foundation

/// Clean a domain string by removing protocol, www prefix, and paths
/// - Parameter input: Raw domain or URL string
/// - Returns: Cleaned domain (e.g., "twitter.com")
func cleanDomain(_ input: String) -> String {
    var cleaned: String = input.lowercased().trimmingCharacters(in: .whitespaces)
    if cleaned.hasPrefix("http://") { cleaned = String(cleaned.dropFirst(7)) }
    if cleaned.hasPrefix("https://") { cleaned = String(cleaned.dropFirst(8)) }
    if cleaned.hasPrefix("www.") { cleaned = String(cleaned.dropFirst(4)) }
    if let slash = cleaned.firstIndex(of: "/") { cleaned = String(cleaned[..<slash]) }
    return cleaned
}

/// Validate a cleaned domain
/// - Parameters:
///   - domain: Domain already passed through `cleanDomain`
///   - exampleDomain: Valid domain to suggest when the format is wrong
/// - Returns: A user-facing error message, or nil if the domain is valid
func validateDomainFormat(_ domain: String, exampleDomain: String) -> String? {
    if !domain.contains(".") {
        return "Invalid domain format. Example: \(exampleDomain)"
    }

    let validCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-."))
    if domain.unicodeScalars.contains(where: { !validCharacters.contains($0) }) {
        return "Domain contains invalid characters"
    }

    if domain.contains("..") {
        return "Domain cannot contain consecutive dots"
    }

    if domain.hasPrefix(".") || domain.hasSuffix(".") {
        return "Domain cannot start or end with a dot"
    }

    if domain.hasPrefix("-") || domain.hasSuffix("-") {
        return "Domain cannot start or end with a hyphen"
    }

    if let lastDot = domain.lastIndex(of: "."), domain[domain.index(after: lastDot)...].count < 2 {
        return "Invalid top-level domain"
    }

    return nil
}

/// Outcome of submitting an "Add domain" field
struct DomainInputResult {
    /// Cleaned, valid domains not already in the list, in input order
    var newDomains: [String] = []
    /// Text to leave in the field: unchanged if nothing was added, otherwise the entries
    /// that failed validation, so they can be fixed
    var remainingInput = ""
    /// Message to show under the field, if any
    var error: String?
}

/// Parse an "Add domain" field, which takes a single domain or URL, or a pasted list
/// separated by commas, semicolons, quotes, spaces or new lines (a single-line text
/// field turns pasted line breaks into spaces). Each entry is cleaned with `cleanDomain`.
/// - Parameters:
///   - input: Raw text from the field
///   - existing: Domains already in the list, which are skipped
///   - exampleDomain: Valid domain to suggest when the format is wrong
func parseDomainInput(_ input: String, existing: [String], exampleDomain: String) -> DomainInputResult {
    // Drop URL schemes, then paths, queries and fragments, so separators inside a URL
    // don't split it. Each scheme becomes a space, keeping comma-separated URLs apart.
    let hosts = input
        .replacingOccurrences(of: "https?://", with: " ", options: [.regularExpression, .caseInsensitive])
        .replacingOccurrences(of: "[/?#][^\\s\"']*", with: "", options: .regularExpression)
    let separators = CharacterSet(charactersIn: ",;\"'").union(.whitespacesAndNewlines)
    let entries = hosts.components(separatedBy: separators).map(cleanDomain).filter { !$0.isEmpty }
    var result = DomainInputResult(remainingInput: input)
    guard !entries.isEmpty else {
        result.error = "Please enter a domain"
        return result
    }

    var seen = Set(existing)
    var rejected: [String] = []
    for entry in entries where seen.insert(entry).inserted {
        if let error = validateDomainFormat(entry, exampleDomain: exampleDomain) {
            rejected.append(entry)
            if rejected.count == 1 { result.error = error }
        } else {
            result.newDomains.append(entry)
        }
    }
    if !result.newDomains.isEmpty {
        result.remainingInput = rejected.joined(separator: ", ")
    }

    if rejected.count > 1 {
        result.error = "\(rejected.count) entries aren't valid domains"
    } else if rejected.isEmpty && result.newDomains.isEmpty {
        result.error = entries.count == 1 ? "This domain is already in the list" : "These domains are already in the list"
    }
    return result
}

/// Clean a URL pattern by removing protocol and www prefix (keeps path)
/// - Parameter input: Raw URL pattern string
/// - Returns: Cleaned pattern (e.g., "youtube.com/shorts")
func cleanURLPattern(_ input: String) -> String {
    var cleaned = input.lowercased().trimmingCharacters(in: .whitespaces)
    if cleaned.hasPrefix("http://") { cleaned = String(cleaned.dropFirst(7)) }
    if cleaned.hasPrefix("https://") { cleaned = String(cleaned.dropFirst(8)) }
    if cleaned.hasPrefix("www.") { cleaned = String(cleaned.dropFirst(4)) }
    return cleaned
}

/// Extract domain from a URL pattern (strips path)
/// - Parameter pattern: URL pattern string
/// - Returns: Domain portion only
func extractDomain(from pattern: String) -> String {
    var domain = pattern.lowercased()
    if domain.hasPrefix("http://") { domain = String(domain.dropFirst(7)) }
    if domain.hasPrefix("https://") { domain = String(domain.dropFirst(8)) }
    if domain.hasPrefix("www.") { domain = String(domain.dropFirst(4)) }
    if let slash = domain.firstIndex(of: "/") { domain = String(domain[..<slash]) }
    return domain
}
