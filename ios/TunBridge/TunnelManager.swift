import Foundation
import NetworkExtension

/// iOS tunnel manager. Configs (private keys) live in the Keychain via
/// ConfigStore (review H-13); providerConfiguration carries only references.
/// Non-secret state (fail-over events, generation, budget) stays in the
/// app-group UserDefaults.
enum TunnelManager {
    static let suite = "group.com.sethtn.tunbridge"
    static let defaults = UserDefaults(suiteName: suite)

    @discardableResult
    static func saveConfig(_ config: String) -> Bool { ConfigStore.save(config, forKey: ConfigStore.keyConfig) }
    static func loadConfig() -> String? {
        if let v = ConfigStore.load(ConfigStore.keyConfig) { return v }
        // R2-7: one-time migration from pre-Keychain defaults storage, else an
        // app update silently disables fail-over (empty fallbacks).
        if let legacy = defaults?.string(forKey: "wgConfig"), !legacy.isEmpty {
            // R3 (N-3/F4/F-6/F3-2/N5): never destroy the only copy — delete the
            // legacy defaults value only after the Keychain write is confirmed.
            if ConfigStore.save(legacy, forKey: ConfigStore.keyConfig) {
                defaults?.removeObject(forKey: "wgConfig")
            }
            return legacy
        }
        return nil
    }
    @discardableResult
    static func saveFailover(_ fallbackConfig: String, enabled: Bool) -> Bool {
        defaults?.set(enabled, forKey: "failoverEnabled")
        return ConfigStore.save(fallbackConfig, forKey: ConfigStore.keyFallback)
    }
    static func loadFallbackConfig() -> String {
        if let v = ConfigStore.load(ConfigStore.keyFallback) { return v }
        if let legacy = defaults?.string(forKey: "wgFallbackConfig"), !legacy.isEmpty {
            if ConfigStore.save(legacy, forKey: ConfigStore.keyFallback) {
                defaults?.removeObject(forKey: "wgFallbackConfig")
            }
            return legacy
        }
        return ""
    }

    // Ben 2026-12-22: all automation ON by default; every tunable is user-settable in the
    // app UI and persisted in the app-group defaults, which the extension reads each tick.
    static func loadFailoverEnabled() -> Bool { defaults?.bool(forKey: "failoverEnabled") ?? true }
    static func loadDDNSRecoveryEnabled() -> Bool { defaults?.bool(forKey: "ddnsRecoveryEnabled") ?? true }
    static func intSetting(_ key: String, _ def: Int) -> Int {
        guard let d = defaults, d.object(forKey: key) != nil else { return def }
        return d.integer(forKey: key)
    }
    static func setIntSetting(_ key: String, _ v: Int) {
        defaults?.set(v, forKey: key)
        bumpGeneration() // apply to a running tunnel's coordinator (cancels in-flight work)
    }
    static func setBoolSetting(_ key: String, _ v: Bool) {
        defaults?.set(v, forKey: key)
        bumpGeneration()
    }

    static func lastFailoverEvent() -> String { defaults?.string(forKey: "lastFailoverEvent") ?? "none" }
    static func bumpGeneration() {
        // manual user action: cancels any in-flight fail-over switch
        defaults?.set((defaults?.integer(forKey: "failoverGeneration") ?? 0) + 1, forKey: "failoverGeneration")
    }

    static func start(completion: @escaping (Error?) -> Void) {
        bumpGeneration()
        let mgr = NEVPNManager.shared()
        mgr.loadFromPreferences { _ in
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = "com.sethtn.tunbridge.PacketTunnel"
            proto.serverAddress = "TunBridge" // R2-15: NE validation may require it
            proto.providerConfiguration = [
                "configRef": ConfigStore.keyConfig,
                "fallbackRef": ConfigStore.keyFallback,
                "failoverEnabled": NSNumber(value: loadFailoverEnabled()),
            ]
            mgr.protocolConfiguration = proto
            mgr.isEnabled = true
            mgr.saveToPreferences { err in
                if let err = err { completion(err); return }
                mgr.loadFromPreferences { _ in
                    do { try mgr.connection.startVPNTunnel(); completion(nil) }
                    catch { completion(error) }
                }
            }
        }
    }

    static func stop() {
        bumpGeneration()
        NEVPNManager.shared().connection.stopVPNTunnel()
    }
}
