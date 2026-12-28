import Foundation
import NetworkExtension
import SystemExtensions

/// macOS tunnel manager. Unlike iOS (NEVPNManager.shared), macOS uses
/// NETunnelProviderManager. Configs live in the Keychain via ConfigStore
/// (review H-13); providerConfiguration carries only references. Managers are
/// matched by provider bundle id (review: managers?.first could reconfigure
/// another VPN's profile).
enum TunnelManager {
    static let suite = ConfigStore.appGroup
    static let defaults = UserDefaults(suiteName: suite)
    static let providerBundleId = "com.sethtn.tunbridge.mac.PacketTunnel"

    @discardableResult
    static func saveConfig(_ config: String) -> Bool { ConfigStore.save(config, forKey: ConfigStore.keyConfig) }

    // 2026-12-24 (Ben): tunnel display name — set from the imported file's name (upstream
    // wg-tunnel names tunnels from the .conf filename); renameable in the detail view.
    /// 2026-12-24: app-side file log in the group container (readable headless over ssh).
    static func log(_ msg: String) {
        NSLog("TunBridgeMac: %@", msg)
        if let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ConfigStore.appGroup) {
            let url = dir.appendingPathComponent("app.log")
            let line = "\(Date().ISO8601Format()) \(msg)\n"
            if let h = try? FileHandle(forWritingTo: url) {
                try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8)); try? h.close()
            } else {
                try? line.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    static func lastStartError() -> String {
        ConfigStore.sharedDefaults()?.string(forKey: "lastStartError") ?? ""
    }
    static func clearStartError() {
        ConfigStore.sharedDefaults()?.removeObject(forKey: "lastStartError")
        _ = ConfigStore.save("", forKey: "lastStartError")
    }

    static func tunnelName() -> String {
        guard let d = defaults, let n = d.string(forKey: "tunnelName"), !n.isEmpty else { return "TunBridge" }
        return n
    }
    static func setTunnelName(_ n: String) {
        let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults?.set(t.isEmpty ? "TunBridge" : t, forKey: "tunnelName")
    }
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
        bumpGeneration() // R4: running coordinator must re-read enabled/fallbacks, not keep stale copy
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
    // R4 (review): UserDefaults.bool returns false for a MISSING key, so `?? true` never fired —
    // fresh installs silently got fail-over/DDNS OFF despite the ON-by-default decision.
    static func loadFailoverEnabled() -> Bool {
        guard let d = defaults, d.object(forKey: "failoverEnabled") != nil else { return true }
        return d.bool(forKey: "failoverEnabled")
    }
    static func loadDDNSRecoveryEnabled() -> Bool {
        guard let d = defaults, d.object(forKey: "ddnsRecoveryEnabled") != nil else { return true }
        return d.bool(forKey: "ddnsRecoveryEnabled")
    }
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

    static func lastFailoverEvent() -> String {
        if let v = defaults?.string(forKey: "lastFailoverEvent"), !v.isEmpty { return v }
        if let v = ConfigStore.load("lastFailoverEvent"), !v.isEmpty { return v } // R4: sysex-on-macOS writes here
        return "none"
    }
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
    // R4 (review): one delegate PER REQUEST (the old shared singleton clobbered callbacks on
    // concurrent starts), retained until its callback fires. Replacement only when the incoming
    // extension is same-team and not older — otherwise cancel (no silent downgrade).
    private final class SysexActivationDelegate: NSObject, OSSystemExtensionRequestDelegate {
        let onActivated: () -> Void
        let onFailed: (Error) -> Void
        let onNeedsApproval: () -> Void
        init(onActivated: @escaping () -> Void, onFailed: @escaping (Error) -> Void, onNeedsApproval: @escaping () -> Void) {
            self.onActivated = onActivated
            self.onFailed = onFailed
            self.onNeedsApproval = onNeedsApproval
        }
        func request(_ request: OSSystemExtensionRequest,
                     actionForReplacingExtension existing: OSSystemExtensionProperties,
                     withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
            // SDK fact (verified vs macOS SDK header): OSSystemExtensionProperties has NO
            // teamIdentifier — only bundleIdentifier/bundleVersion/isEnabled etc. Both sides
            // are our own embedded sysex, so bundle ID equality + version guard is the check.
            guard ext.bundleIdentifier == existing.bundleIdentifier,
                  ext.bundleVersion.compare(existing.bundleVersion, options: .numeric) != .orderedAscending else {
                onFailed(NSError(domain: "TunBridge", code: 10, userInfo: [NSLocalizedDescriptionKey: "sysex replacement rejected (different team or older version)"]))
                return .cancel
            }
            return .replace
        }
        func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
            NSLog("TunBridge: system extension needs user approval in System Settings")
            onNeedsApproval()
        }
        func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
            if case .completed = result { onActivated() }
            else { onFailed(NSError(domain: "TunBridge", code: 9, userInfo: [NSLocalizedDescriptionKey: "system extension activation did not complete"])) }
        }
        func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
            onFailed(error)
        }
    }
    private static var pendingDelegate: (NSObject & OSSystemExtensionRequestDelegate)?

    #if DEBUG
    /// Debug-only: submit a deactivation request for the installed sysex so a fresh
    /// version can be installed (removal still needs approval in System Settings).
    static func deactivateSysex() {
        log("deactivateSysex() called")
        let delegate = SysexDeactivationDelegate()
        pendingDelegate = delegate
        let request = OSSystemExtensionRequest.deactivationRequest(
            forExtensionWithIdentifier: providerBundleId,
            queue: .main
        )
        request.delegate = delegate
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    private final class SysexDeactivationDelegate: NSObject, OSSystemExtensionRequestDelegate {
        func request(_ request: OSSystemExtensionRequest,
                     actionForReplacingExtension existing: OSSystemExtensionProperties,
                     withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
            .replace
        }
        func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
            log("deactivation needs user approval in System Settings")
        }
        func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
            log("deactivation finished: \(result.rawValue)")
        }
        func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
            log("deactivation failed: \(error.localizedDescription)")
        }
    }
    #endif

    static func start(completion: @escaping (Error?) -> Void) {
        log("start() called")
        bumpGeneration()
        // R4: OSSystemExtensionManager has no public "list extensions" API in the current
        // SDK (verified vs header), so no pre-check; sysextd treats a repeat activation
        // request for an already-active extension as an immediate .completed.
        let delegate = SysexActivationDelegate(
            onActivated: { log("sysex activation completed"); startVPN(completion: completion) },
            onFailed: { log("sysex activation failed: \($0.localizedDescription)"); completion($0) },
            onNeedsApproval: { completion(NSError(domain: "TunBridge", code: 11, userInfo: [NSLocalizedDescriptionKey: "approve the system extension in System Settings > General > Login Items & Extensions, then retry"])) }
        )
        pendingDelegate = delegate // retain for the request lifetime
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: "com.sethtn.tunbridge.mac.PacketTunnel",
            queue: .main
        )
        request.delegate = delegate
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    private static func startVPN(completion: @escaping (Error?) -> Void) {
        log("startVPN: loadAllFromPreferences…")
        NETunnelProviderManager.loadAllFromPreferences { managers, err in
            if let err = err { log("loadAll err: \(err.localizedDescription)"); completion(err); return }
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
                log("saving preferences…")
                mgr.saveToPreferences { err in
                    if let err = err { log("saveToPreferences err: \(err.localizedDescription)"); completion(err); return }
                    log("preferences saved")
                    mgr.loadFromPreferences { err in
                        if let err = err { completion(err); return }
                        do {
                            clearStartError()
                            try mgr.connection.startVPNTunnel()
                            log("startVPNTunnel called OK")
                            completion(nil)
                        } catch {
                            log("startVPNTunnel threw: \(error.localizedDescription)")
                            completion(error)
                        }
                    }
                }
            }
        }
    }

    // R4 (review): UI status must track the real tunnel status, not the start call's nil error.
    // 2026-12-24: must NOT block the calling thread — loadAllFromPreferences can take seconds with
    // a sysex installed; the old currentStatusSync() semaphore froze the main thread on every
    // tab switch (Ben-reported UI lag). Initial callback is async too.
    @discardableResult
    static func observeStatus(_ cb: @escaping (NEVPNStatus) -> Void) -> Any {
        status { cb($0) }
        let t = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in
            status { cb($0) }
        }
        return t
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
