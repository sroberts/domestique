import Foundation
import Security

/// The personal access token, in the Keychain. It is readable after the
/// first unlock, because the band can wake the app while the phone is
/// locked, and it never leaves this device.
enum TokenStore {
    struct Failure: Error, LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Keychain error \(status)" }
    }

    private static func query(modern: Bool = true) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "net.domestique.app.token",
            kSecAttrAccount as String: "pat",
        ]
        #if os(macOS)
        // The iOS-style keychain, so the item is this app's alone and
        // honours the accessibility class. An ad-hoc signed build has no
        // keychain-access-groups entitlement for it; that falls back to the
        // login keychain (`modern: false`).
        if modern { q[kSecUseDataProtectionKeychain as String] = true }
        #endif
        return q
    }

    /// The saved token, or nil.
    static func read() -> String? {
        for modern in variants {
            var q = query(modern: modern)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data {
                return String(data: data, encoding: .utf8)
            }
        }
        return nil
    }

    /// Replaces the saved token.
    static func save(_ token: String) throws {
        delete()
        var status = errSecMissingEntitlement
        for modern in variants {
            var q = query(modern: modern)
            q[kSecValueData as String] = Data(token.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(q as CFDictionary, nil)
            if status != errSecMissingEntitlement { break }
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func delete() {
        for modern in variants { SecItemDelete(query(modern: modern) as CFDictionary) }
    }

    /// The data-protection keychain first; on the Mac, the login keychain too.
    private static var variants: [Bool] {
        #if os(macOS)
        [true, false]
        #else
        [true]
        #endif
    }
}
