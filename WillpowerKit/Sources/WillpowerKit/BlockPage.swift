import Foundation

/// The page a blocked tab shows instead of a website.
///
/// Its address carries the reason and the website, so the page can say why and go back when the block ends,
/// even after the app or the browser restarts. All of it follows the "#", which never leaves this Mac.
public struct BlockPage: Sendable, Equatable {
    public let reason: TabRules.Reason
    /// The address the tab was sent away from.
    public let origin: String

    public init(reason: TabRules.Reason, origin: String) {
        self.reason = reason
        self.origin = origin
    }

    /// Reads the address of a tab. Nil when it shows something else than `file`, or was already told to go back.
    public init?(address: String, file: URL) {
        guard let components = URLComponents(string: address), components.scheme == "file", components.path == file.path,
              let fragment = components.percentEncodedFragment else { return nil }
        var values: [String: String] = [:]
        for item in fragment.split(separator: "&") {
            let parts = item.split(separator: "=", maxSplits: 1)
            values[String(parts[0])] = parts.count > 1 ? String(parts[1]).removingPercentEncoding : ""
        }
        guard values["ended"] == nil, let origin = values["from"], !origin.isEmpty else { return nil }
        if let site = values["site"] {
            reason = .site(site)
        } else if let keyword = values["keyword"] {
            reason = .keyword(keyword)
        } else if values["adult"] != nil {
            reason = .adultContent
        } else {
            return nil
        }
        self.origin = origin
    }

    /// The address that shows the page. With `hasEnded`, it tells an open page to go back to `origin`.
    public func address(file: URL, hasEnded: Bool = false) -> URL? {
        var fragment = switch reason {
        case .site(let site): "site=" + Self.encode(site)
        case .keyword(let keyword): "keyword=" + Self.encode(keyword)
        case .adultContent: "adult"
        }
        fragment += "&from=" + Self.encode(origin)
        if hasEnded { fragment += "&ended" }
        return URL(string: file.absoluteString + "#" + fragment)
    }

    /// The page reads the values as a form, where "+" means a space, so everything but plain letters is encoded.
    private static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
