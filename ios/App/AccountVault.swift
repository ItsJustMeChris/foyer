import FoyerKit
import Foundation
import Security

/// Separate from the installed Live TV source. Disconnecting a media library
/// must neither remove a playlist nor clear a different provider's settings.
enum AccountVault {
    enum Login: Codable {
        case plex(owner: String, current: String)
        case kino(KinoTokens)
    }
    struct Registration: Codable {
        let id: String
        let secret: String
    }

    private static func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.foyer.live.library", kSecAttrAccount: name]
    }

    static func read<T: Decodable>(_ key: String) -> T? {
        var q = query(key)
        q[kSecReturnData] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, as name: String) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let q = query(name)
        let attributes: [CFString: Any] = [
            kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status != errSecItemNotFound { return status == errSecSuccess }
        return SecItemAdd(q.merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func clear(_ key: String) -> Bool {
        let status = SecItemDelete(query(key) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
