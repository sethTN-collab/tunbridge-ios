import Foundation
import NetworkExtension

enum TunnelManager {
    static let suite = "group.com.sethtn.tunbridge"
    static let defaults = UserDefaults(suiteName: suite)

    static func saveConfig(_ config: String) { defaults?.set(config, forKey: "wgConfig") }
    static func loadConfig() -> String? { defaults?.string(forKey: "wgConfig") }

    static func start(completion: @escaping (Error?) -> Void) {
        let mgr = NEVPNManager.shared()
        mgr.loadFromPreferences { _ in
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = "com.sethtn.tunbridge.PacketTunnel"
            proto.providerConfiguration = ["wgConfig": loadConfig() ?? ""]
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
        NEVPNManager.shared().connection.stopVPNTunnel()
    }
}
