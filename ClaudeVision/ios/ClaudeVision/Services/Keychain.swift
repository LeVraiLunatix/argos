import Foundation
import Security

/// Secrets (channel token, Sona session, PRIM key) live in the iOS Keychain, on this iPhone only.
enum Keychain {
    static func load(_ service: String) -> String {
        var query = item(service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// An empty value removes the secret. False when iOS refused to keep it.
    @discardableResult
    static func save(_ value: String, _ service: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(item(service) as CFDictionary)
        guard !trimmed.isEmpty else { return true }
        var add = item(service)
        add[kSecValueData as String] = Data(trimmed.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    private static func item(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "token"]
    }
}
