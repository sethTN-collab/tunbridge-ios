import Foundation
import Security

/// Keychain-backed config storage (review round 1, H-13/MAC-1/M5: private keys
/// must NOT sit in plaintext app-group UserDefaults or in providerConfiguration,
/// which networkd persists). The app writes; the packet-tunnel extension reads;
/// both share one keychain access group derived from the app group.
///
/// Access-group prefix discovery: a probe item added WITHOUT an explicit access
/// group lands in the process default group ("<teamID>.<bundleID>"); reading its
/// attributes back yields the team prefix, which we combine with the app group.
/// Requires the keychain-access-groups entitlement:
///   $(AppIdentifierPrefix)group.com.sethtn.tunbridge
/// (added to app + extension entitlements on both platforms).
enum ConfigStore {
    static let appGroup = "group.com.sethtn.tunbridge"
    static let keyConfig = "wgConfig"
    static let keyFallback = "wgFallbackConfig"

    private static var cachedAccessGroup: String?

    private static var accessGroup: String? {
        if let g = cachedAccessGroup { return g }
        let probeAccount = "tunbridge-prefix-probe"
        let probeQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: probeAccount,
        ]
        SecItemDelete(probeQuery as CFDictionary)
        var add = probeQuery
        add[kSecValueData as String] = Data([0])
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return nil }
        var query = probeQuery
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        SecItemDelete(probeQuery as CFDictionary)
        guard status == errSecSuccess,
              let dict = result as? [String: Any],
              let full = dict[kSecAttrAccessGroup as String] as? String,
              let dot = full.firstIndex(of: ".") else { return nil }
        // full = "<teamID>.<bundleID>"; team IDs contain no dots, so the first
        // dot terminates the prefix. Works from both app and extension processes.
        let group = String(full[...dot]) + appGroup
        cachedAccessGroup = group
        return group
    }

    @discardableResult
    static func save(_ value: String, forKey key: String) -> Bool {
        guard let group = accessGroup, let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func load(_ key: String) -> String? {
        guard let group = accessGroup else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String) {
        guard let group = accessGroup else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
