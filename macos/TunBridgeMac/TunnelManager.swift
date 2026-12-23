import Foundation
import NetworkExtension
import SystemExtensions

/// macOS tunnel manager. Unlike iOS (NEVPNManager.shared), macOS uses
/// NETunnelProviderManager. Configs live in the Keychain via ConfigStore
/// (review H-13); providerConfiguration carries only references. Managers are
/// matched by provider bundle id (review: managers?.first could reconfigure
/// another VPN's profile).
enum TunnelManager {
    static let suite = "group.com.sethtn.tunbridge"
    static let defaults = UserDefaults(suiteName: suite)
    static let providerBundleId = "com.sethtn.tunbridge.mac.PacketTunnel"

    @discardableResult
    static func saveConfig(_ config: String) -> Bool { ConfigStore.save(config, forKey: ConfigStore.keyConfig) }
    static func loadConfig() -> String? {
        if let v = ConfigStore.load(ConfigStore.keyConfig) { return v }
        // R2-7: one-time migration from pre-Keychain defaults storage.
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

    /// The manager belonging to THIS app (review: never mutate managers?.first).
    private static func ourManager(_ managers: [NETunnelProviderManager]?) -> NETunnelProviderManager? {
        managers?.first { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerBundleId }
    }

    /// Delegate for system-extension activation (Ben 2026-12-22: the macOS packet-tunnel
    /// provider is a SYSTEM extension — required for Developer ID distribution, TN3134).
    private final class SysexActivationDelegate: NSObject, OSSystemExtensionRequestDelegate {
        static let shared = SysexActivationDelegate()
        var onActivated: (() -> Void)?
        var onFailed: ((Error) -> Void)?
        func request(_ request: OSSystemExtensionRequest,
                     actionForReplacingExtension existing: OSSystemExtensionProperties,
                     withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
            return .replace
        }
        func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
            NSLog("TunBridge: system extension needs user approval in System Settings")
        }
        func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
            if case .completed = result { onActivated?() }
            else { onFailed?(NSError(domain: "TunBridge", code: 9, userInfo: [NSLocalizedDescriptionKey: "system extension activation did not complete"])) }
        }
        func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
            onFailed?(error)
        }
    }

    static func start(completion: @escaping (Error?) -> Void) {
        bumpGeneration()
        let delegate = SysexActivationDelegate.shared
        delegate.onActivated = { startVPN(completion: completion) }
        delegate.onFailed = { completion($0) }
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: "com.sethtn.tunbridge.mac.PacketTunnel",
            queue: .main
        )
        request.delegate = delegate
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    private static func startVPN(completion: @escaping (Error?) -> Void) {
        NETunnelProviderManager.loadAllFromPreferences { managers, err in
            if let err = err { completion(err); return }
            let mgr = ourManager(managers) ?? NETunnelProviderManager()
            mgr.loadFromPreferences { err in
                if let err = err { completion(err); return }
                let proto = NETunnelProviderProtocol()
                proto.providerBundleIdentifier = providerBundleId
                proto.serverAddress = "TunBridge"
                proto.providerConfiguration = [
                    "configRef": ConfigStore.keyConfig,
                    "fallbackRef": ConfigStore.keyFallback,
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
            ourManager(managers)?.connection.stopVPNTunnel()
        }
    }

    static func status(completion: @escaping (NEVPNStatus) -> Void) {
        NETunnelProviderManager.loadAllFromPreferences { managers, _ in
            completion(ourManager(managers)?.connection.status ?? .invalid)
        }
    }
}
