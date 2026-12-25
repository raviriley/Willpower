import Foundation

/// Decides when to tell the user that blocking was switched off on another device: at once, and then once a
/// day until it is back on.
public struct ProtectionAlerts: Codable, Sendable, Equatable {
    static let interval: TimeInterval = 86_400
    /// A device that stays silent this long was probably sold or erased.
    static let longestSilence: TimeInterval = 30 * 86_400

    private var lastAlerts: [UUID: Date] = [:]

    public init() {}

    /// Returns the devices to warn about now, and remembers that it did. Macs are left out, because their
    /// helper also stops for updates.
    public mutating func due(for devices: [SyncedDevice], now: Date) -> [SyncedDevice] {
        let unprotected = devices.filter { !$0.isProtected && $0.kind != .mac && now < $0.lastSeen.addingTimeInterval(Self.longestSilence) }
        let ids = Set(unprotected.map(\.id))
        lastAlerts = lastAlerts.filter { ids.contains($0.key) }
        let due = unprotected.filter { device in lastAlerts[device.id].map { now >= $0.addingTimeInterval(Self.interval) } ?? true }
        for device in due { lastAlerts[device.id] = now }
        return due
    }
}
