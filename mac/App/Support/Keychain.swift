import Foundation
import Security

/// Secrets only, including provider tokens and API keys. Everything else lives in UserDefaults.
enum Keychain {
    private static func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.foyer.mac", kSecAttrAccount: key]
    }

    static func read(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData] = true
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ key: String, _ value: String?) {
        guard let value, !value.isEmpty else { SecItemDelete(query(key) as CFDictionary); return }
        let attributes: [CFString: Any] = [kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]
        if SecItemUpdate(query(key) as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query(key).merging(attributes) { $1 } as CFDictionary, nil)
        }
    }
}
