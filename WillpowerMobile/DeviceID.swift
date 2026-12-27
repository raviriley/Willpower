import Foundation
import Security

/// Names this device to the others that sync. The keychain keeps it when the user deletes and reinstalls the app, so the
/// other devices do not list this one twice. A backup does not carry it to a new phone.
enum DeviceID {
    private static let key = "deviceID"
    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "raviriley.Willpower.mobile",
        kSecAttrAccount: key
    ]

    /// `defaults` holds the ID of earlier versions, and of builds that cannot use the keychain.
    static func load(from defaults: UserDefaults) -> UUID {
        if let id = read() { return id }
        let id = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
        if save(id) { defaults.removeObject(forKey: key) } else { defaults.set(id.uuidString, forKey: key) }
        return id
    }

    private static func read() -> UUID? {
        var result: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return UUID(uuidString: String(decoding: data, as: UTF8.self))
    }

    private static func save(_ id: UUID) -> Bool {
        let new = item.merging([
            kSecValueData: Data(id.uuidString.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}
