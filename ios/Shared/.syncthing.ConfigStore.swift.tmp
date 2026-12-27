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
///   $(AppIdentifierPrefix)group.com.sethtn.tunbridge.{ios,mac} — per-platform (Ben 2026-12-22)
/// (added to app + extension entitlements on both platforms).
enum ConfigStore {
    // Ben 2026-12-22: SPLIT app group per platform — the shared suite let an Apple-Silicon
    // Mac running both the iOS and macOS apps crosstalk fail-over state (R2-16). Dev-only
    // change (nothing shipped), so renaming now orphans nothing.
    #if os(macOS)
    static let appGroup = "group.com.sethtn.tunbridge.mac"
    #else
    static let appGroup = "group.com.sethtn.tunbridge.ios"
    #endif
    static let keyConfig = "wgConfig"

    static func sharedDefaults() -> UserDefaults? {
        #if os(macOS)
        // R4 (review): on macOS the system extension runs as ROOT, where
        // UserDefaults(suiteName:) resolves under /var/root, so the app group
        // would never be shared with the logged-in user's app. Point HOME at the
        // console user BEFORE any CFPreferences resolution so the suite lands on
        // /Users/<user>/Library/Group Containers/<appGroup>.plist. (UserDefaults
        // (contentsOfFile:) no longer exists in the macOS 15 SDK.)
        // main.swift also sets this at process start; this is the lazy-init backstop.
        if getuid() == 0, let user = consoleUser() {
            setenv("HOME", "/Users/\(user)", 1)
        }
        #endif
        return UserDefaults(suiteName: appGroup)
    }

    #if os(macOS)
    private static func consoleUser() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/stat")
        p.arguments = ["-f", "%Su", "/dev/console"]
        let pipe = Pipe()
        p.standardOutput = pipe
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let data = try? pipe.fileHandleForReading.readToEnd(),
              let user = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !user.isEmpty, user != "root", user != "loginwindow"
        else { return nil }
        return user
    }
    #endif

    static let keyFallback = "wgFallbackConfig"

    private static var cachedAccessGroup: String?
    private static let lock = NSLock() // R2-13: discovery is racy without it

    private static var accessGroup: String? {
        lock.lock()
        defer { lock.unlock() }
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
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        // R2-13: a racing process may have added the probe first — duplicate means
        // the item exists, which is what we want to read attributes from.
        guard addStatus == errSecSuccess || addStatus == errSecDuplicateItem else { return nil }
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
        // R2-13/N-16: upsert, never delete-then-add — a failed add must not
        // destroy the previous config.
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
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
