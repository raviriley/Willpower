#if os(macOS)
import Foundation
import CoreServices

private let logger = WillpowerLogger.browser

/// Whether the user lets Willpower read a browser's tabs.
public enum BrowserAccess: String, Sendable {
    case allowed
    case denied
    case notAskedYet
}

public struct BrowserStatus: Equatable, Sendable {
    public let isRunning: Bool
    /// Nil when Willpower has not seen this browser open yet.
    public let access: BrowserAccess?

    public init(isRunning: Bool, access: BrowserAccess?) {
        self.isRunning = isRunning
        self.access = access
    }

    var canReadTabs: Bool { isRunning && access == .allowed }
}

/// macOS says whether Willpower may control a browser only while that browser is open.
/// This keeps the last answer, so a closed browser does not look like one the user must still allow.
struct BrowserAccessMemory {
    static let key = "willpower.local.browserAccess"
    let defaults: UserDefaults

    /// `reply` is what `AEDeterminePermissionToAutomateTarget` returned.
    func status(of bundleIdentifier: String, reply: OSStatus) -> BrowserStatus {
        var saved = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        let remembered = saved[bundleIdentifier].flatMap(BrowserAccess.init)

        let access: BrowserAccess
        switch reply {
        case noErr: access = .allowed
        case OSStatus(errAEEventNotPermitted): access = .denied
        case OSStatus(errAEEventWouldRequireUserConsent): access = .notAskedYet
        case OSStatus(procNotFound): return BrowserStatus(isRunning: false, access: remembered)
        default:
            logger.error("Unexpected Automation status for \(bundleIdentifier): \(reply)")
            return BrowserStatus(isRunning: true, access: remembered)
        }

        if access != remembered {
            saved[bundleIdentifier] = access.rawValue
            defaults.set(saved, forKey: Self.key)
        }
        return BrowserStatus(isRunning: true, access: access)
    }
}
#endif
