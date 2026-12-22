import Foundation
import NetworkExtension

/// macOS tunnel manager. Unlike iOS (NEVPNManager.shared), macOS uses
/// NETunnelProviderManager. Shares the app-group suite with iOS so config and
/// fail-over state are common across platforms.
enum TunnelManager {
    static let suite = "group.com.sethtn.tunbridge"
    static let defaults = UserDefaults(suiteName: suite)
    static let providerBundleId = "com.sethtn.tunbridge.mac.PacketTunnel"

    static func saveConfig(_ config: String) { defaults?.set(config, forKey: "wgConfig") }
    static func loadConfig() -> String? { defaults?.string(forKey: "wgConfig") }
    static func saveFailover(_ fallbackConfig: String, enabled: Bool) {
        defaults?.set(fallbackConfig, forKey: "wgFallbackConfig")
        defaults?.set(enabled, forKey: "failoverEnabled")
    }
    static func loadFallbackConfig() -> String { defaults?.string(forKey: "wgFallbackConfig") ?? "" }
    static func loadFailoverEnabled() -> Bool { defaults?.bool(forKey: "failoverEnabled") ?? false }
    static func lastFailoverEvent() -> String { defaults?.string(forKey: "lastFailoverEvent") ?? "none" }
    static func bumpGeneration() {
        // manual user action: cancels any in-flight fail-over switch
        defaults?.set((defaults?.integer(forKey: "failoverGeneration") ?? 0) + 1, forKey: "failoverGeneration")
    }

    static func start(completion: @escaping (Error?) -> Void) {
        bumpGeneration()
        NETunnelProviderManager.loadAllFromPreferences { managers, err in
            if let err = err { completion(err); return }
            let mgr = managers?.first ?? NETunnelProviderManager()
            mgr.loadFromPreferences { err in
                if let err = err { completion(err); return }
                let proto = NETunnelProviderProtocol()
                proto.providerBundleIdentifier = providerBundleId
                proto.serverAddress = "TunBridge"
                let fallback = loadFallbackConfig()
                proto.providerConfiguration = [
                    "wgConfig": loadConfig() ?? "",
                    "wgFallbackConfigs": fallback.isEmpty ? [] : [fallback],
                    "failoverEnabled": NSNumber(value: loadFailoverEnabled()),
                ]
                mgr.protocolConfiguration = proto
                mgr.isEnabled = true
                mgr.saveToPreferences { err in
                    if let err = err { completion(err); return }
                    mgr.loadFromPreferences { err in
                        if let err = err { completion(err); return }
                        do {
                            try mgr.connection.startVPNTunnel()
                            completion(nil)
                        } catch {
                            completion(error)
                        }
                    }
                }
            }
        }
    }

    static func stop() {
        bumpGeneration()
        NETunnelProviderManager.loadAllFromPreferences { managers, _ in
            managers?.first?.connection.stopVPNTunnel()
        }
    }

    static func status(completion: @escaping (NEVPNStatus) -> Void) {
        NETunnelProviderManager.loadAllFromPreferences { managers, _ in
            completion(managers?.first?.connection.status ?? .invalid)
        }
    }
}
