import Foundation

public enum DomainParseError: Error, Equatable {
    case empty
    case missingDot
    case invalidCharacters
    case consecutiveDots
    case edgeDot
    case edgeHyphen
    case invalidTopLevelDomain
    case spacesInPattern

    public func message(example: String = "example.com", pattern: Bool = false) -> String {
        switch self {
        case .empty: return pattern ? "Enter a URL pattern." : "Enter a website."
        case .missingDot: return pattern ? "Enter a URL pattern like \(example)." : "Enter a website like \(example)."
        case .invalidCharacters: return "A website can only have letters, numbers, dots, and hyphens."
        case .consecutiveDots: return "A website can't have two dots in a row."
        case .edgeDot: return "A website can't start or end with a dot."
        case .edgeHyphen: return "A website can't start or end with a hyphen."
        case .invalidTopLevelDomain: return "The part after the last dot is too short."
        case .spacesInPattern: return "A URL pattern can't have spaces."
        }
    }
}

public struct ParsedURLPattern: Equatable {
    public let pattern: String
    public let domain: String
}

public struct DomainInputResult {
    public var newDomains: [String] = []
    public var remainingInput = ""
    public var error: String?
}

public enum DomainParser {
    public static func domain(_ input: String) -> Result<String, DomainParseError> {
        let value = normalized(input, keepPath: false)
        guard !value.isEmpty else { return .failure(.empty) }
        if let error = validationError(value) { return .failure(error) }
        return .success(value)
    }

    public static func urlPattern(_ input: String) -> Result<ParsedURLPattern, DomainParseError> {
        let value = normalized(input, keepPath: true)
        guard !value.isEmpty else { return .failure(.empty) }
        guard !value.contains(" ") else { return .failure(.spacesInPattern) }
        let host = String(value.prefix(while: { $0 != "/" }))
        if let error = validationError(host) { return .failure(error) }
        return .success(ParsedURLPattern(pattern: value, domain: host))
    }

    public static func legacyDomain(_ input: String) -> String? {
        let value = normalized(input, keepPath: false)
        return value.isEmpty ? nil : value
    }

    public static func hostName(_ input: String, normalize: Bool = true) -> String? {
        let value = normalize ? normalized(input, keepPath: false) : input.lowercased()
        guard !value.isEmpty, value.count <= 253,
              !value.hasPrefix("-"), !value.hasPrefix(".") else { return nil }
        let validCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))
        guard value.unicodeScalars.allSatisfy({ validCharacters.contains($0) }) else { return nil }
        return value
    }

    public static func paste(_ input: String, existing: [String], exampleDomain: String) -> DomainInputResult {
        let hosts = input
            .replacingOccurrences(of: "https?://", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "[/?#][^\\s\"']*", with: "", options: .regularExpression)
        let separators = CharacterSet(charactersIn: ",;\"'").union(.whitespacesAndNewlines)
        let entries = hosts.components(separatedBy: separators).filter { !normalized($0, keepPath: false).isEmpty }
        var result = DomainInputResult(remainingInput: input)
        guard !entries.isEmpty else {
            result.error = DomainParseError.empty.message()
            return result
        }
        var seen = Set(existing)
        var rejected: [String] = []
        for entry in entries {
            let value = normalized(entry, keepPath: false)
            guard !value.isEmpty, seen.insert(value).inserted else { continue }
            switch domain(entry) {
            case .success(let domain): result.newDomains.append(domain)
            case .failure(let error):
                rejected.append(value)
                if rejected.count == 1 { result.error = error.message(example: exampleDomain) }
            }
        }
        if !result.newDomains.isEmpty { result.remainingInput = rejected.joined(separator: ", ") }
        if rejected.count > 1 { result.error = "\(rejected.count) entries aren't websites." }
        else if rejected.isEmpty && result.newDomains.isEmpty {
            result.error = entries.count == 1 ? "This website is already on the list." : "These websites are already on the list."
        }
        return result
    }

    private static func normalized(_ input: String, keepPath: Bool) -> String {
        var value = input.lowercased().trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("http://") { value = String(value.dropFirst(7)) }
        if value.hasPrefix("https://") { value = String(value.dropFirst(8)) }
        if value.hasPrefix("www.") { value = String(value.dropFirst(4)) }
        if !keepPath, let slash = value.firstIndex(of: "/") { value = String(value[..<slash]) }
        return value
    }

    private static func validationError(_ value: String) -> DomainParseError? {
        if !value.contains(".") { return .missingDot }
        let validCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-."))
        if value.unicodeScalars.contains(where: { !validCharacters.contains($0) }) { return .invalidCharacters }
        if value.contains("..") { return .consecutiveDots }
        if value.hasPrefix(".") || value.hasSuffix(".") { return .edgeDot }
        if value.hasPrefix("-") || value.hasSuffix("-") { return .edgeHyphen }
        if let lastDot = value.lastIndex(of: "."), value[value.index(after: lastDot)...].count < 2 { return .invalidTopLevelDomain }
        return nil
    }
}
