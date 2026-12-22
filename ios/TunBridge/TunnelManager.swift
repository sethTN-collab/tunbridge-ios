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
    static func loadConfig() -> String? { ConfigStore.load(ConfigStore.keyConfig) }
    @discardableResult
    static func saveFailover(_ fallbackConfig: String, enabled: Bool) -> Bool {
        defaults?.set(enabled, forKey: "failoverEnabled")
        return ConfigStore.save(fallbackConfig, forKey: ConfigStore.keyFallback)
    }
    static func loadFallbackConfig() -> String { ConfigStore.load(ConfigStore.keyFallback) ?? "" }
    static func loadFailoverEnabled() -> Bool { defaults?.bool(forKey: "failoverEnabled") ?? false }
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
