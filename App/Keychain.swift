import Foundation
import Security

/// Secrets kept in this iPhone's Keychain: never written to disk in the clear or logged.
enum Keychain {
    enum Item: String {
        /// The Google AI Studio API key.
        case geminiKey = "gemini"
        /// The JSON-encoded pairing with the iCTRL runner.
        case runner
    }

    private static let service = (Bundle.main.bundleIdentifier ?? "stardive") + ".secrets"

    static func get(_ item: Item) -> String? {
        var query = base(item)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ value: String, for item: Item) -> Bool {
        let data = Data(value.utf8)
        let status = SecItemUpdate(base(item) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = base(item)
        add[kSecValueData as String] = data
        // Sessions keep running with the phone locked in a pocket.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func remove(_ item: Item) -> Bool {
        let status = SecItemDelete(base(item) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    private static func base(_ item: Item) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: item.rawValue,
        ]
    }
}
