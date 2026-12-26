import Foundation
import Security
import LocalAuthentication

package enum Keychain {
    private static let service = "local.skynoob.mac"
    private static func item(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    package static func read(_ account: String, interactive: Bool = true) -> String? {
        var query = item(account)
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func addIfMissing(_ value: String, account: String) {
        let data = [kSecValueData as String: Data(value.utf8)]
        SecItemAdd(item(account).merging(data) { _, new in new } as CFDictionary, nil)
    }
    static func remove(_ account: String) { SecItemDelete(item(account) as CFDictionary) }
    package static func save(_ value: String, account: String) -> Bool {
        let data = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(item(account) as CFDictionary, data as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(item(account).merging(data) { _, new in new } as CFDictionary, nil) == errSecSuccess
    }
}

/// The OpenRouter key lives in the login Keychain so it survives restarts.
package enum OpenRouterKey {
    private static var handoff: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Skynoob/openrouter.key")
    }
    package static func valid(_ key: String) -> Bool { key.wholeMatch(of: /sk-or-v1-[a-fA-F0-9]{64}/) != nil }
    package static func load() -> String? {
        // A key left in the handoff file moves into the Keychain the first time it is seen.
        if let text = try? String(contentsOf: handoff, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), valid(text) {
            if Keychain.save(text, account: "openrouter") { try? FileManager.default.removeItem(at: handoff) }
            return text
        }
        return Keychain.read("openrouter").flatMap { valid($0) ? $0 : nil }
    }
    package static func save(_ key: String) -> Bool {
        let text = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return valid(text) && Keychain.save(text, account: "openrouter")
    }
}
