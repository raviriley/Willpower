import Foundation

public enum AdultDomains {
    public static let fileName = "adult-domains.txt"

    /// Reads the list that ships in the app bundle. The daemon sits beside the app in `Contents/MacOS`.
    /// The user can delete that file, so the daemon keeps a copy where only root can reach it.
    public static func load(from url: URL? = defaultURL, copy: URL? = nil) -> [String] {
        if let url, let contents = try? String(contentsOf: url, encoding: .utf8) {
            let domains = domains(in: contents)
            if !domains.isEmpty {
                if let copy { try? contents.write(to: copy, atomically: true, encoding: .utf8) }
                return domains
            }
        }
        return copy.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(domains(in:)) ?? []
    }

    /// The hosts that are on the list, or below a site on it. Searches the file in place, because iOS stops
    /// an extension that uses more than a few megabytes.
    public static func matches(for hosts: Set<String>, in url: URL?) -> Set<String> {
        guard let url, let file = try? Data(contentsOf: url, options: .alwaysMapped), !file.isEmpty else { return [] }
        return file.withUnsafeBytes { bytes in
            hosts.filter { host in
                var site = Substring(host)
                while site.contains(".") {
                    let line = Array("\n\(site)\n".utf8)
                    if memmem(bytes.baseAddress!, bytes.count, line, line.count) != nil { return true }
                    site = site[site.index(after: site.firstIndex(of: ".")!)...]
                }
                return false
            }
        }
    }

    private static func domains(in contents: String) -> [String] {
        contents.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map(String.init)
    }

    public static var defaultURL: URL? {
        Bundle.main.executableURL?.resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Resources/\(fileName)")
    }
}
