import Foundation
import NetworkExtension
import TunBridgeCore

/// Swift-side DDNS recovery + fail-over for TunBridge (option B).
///
/// Design lessons applied from the reviewed Android implementation:
/// - never stop the tunnel: switches go through MobileApplyConfig (IPC set),
///   so the utun interface stays up — no stop/start plaintext gap
/// - DDNS refresh (MobileRefreshEndpoint) is attempted BEFORE failing over
/// - per-switch budget (max 3 per 6h), persisted in the app group
/// - HOLD (keep current tunnel + record reason) when no candidate remains —
///   never stop-all
/// - manual user actions cancel pending switches via a generation counter
private struct PeerStatus: Decodable {
    let endpoint: String
    let handshakeAgeSec: Int64
    let rxBytes: Int64
    let txBytes: Int64
}
private struct TunnelStatus: Decodable {
    let running: Bool
    let name: String?
    let peers: [PeerStatus]
}

final class FailoverCoordinator {
    static let shared = FailoverCoordinator()

    private let defaults = UserDefaults(suiteName: "group.com.sethtn.tunbridge")
    private let queue = DispatchQueue(label: "com.sethtn.tunbridge.failover")
    private var timer: DispatchSourceTimer?

    private let staleThresholdSec: Int64 = 30   // handshake older than this = unhealthy
    private let ddnsGraceSec: Int64 = 15        // wait this long after a DDNS refresh
    private let maxSwitchesPerWindow = 3
    private let windowSec: Int64 = 6 * 3600
    private let tickSec: Int64 = 10

    private var fallbacks: [String] = []
    private var enabled = false
    private var startGeneration = 0
    private var awaitingDDNS: Date?

    func start(fallbackConfigs: [String], enabled: Bool) {
        stop()
        fallbacks = fallbackConfigs
        self.enabled = enabled && !fallbackConfigs.isEmpty
        startGeneration = defaults?.integer(forKey: "failoverGeneration") ?? 0
        defaults?.set(0, forKey: "failoverIndex")
        awaitingDDNS = nil
        guard self.enabled else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .seconds(Int(tickSec)), repeating: .seconds(Int(tickSec)))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
        awaitingDDNS = nil
    }

    private func tick() {
        guard enabled else { return }
        // user action since we started? abort any pending switch
        let gen = defaults?.integer(forKey: "failoverGeneration") ?? 0
        guard gen == startGeneration else { hold("cancelled: user action"); return }

        guard let raw = MobileStatusJSON(),
              let data = raw.data(using: .utf8),
              let status = try? JSONDecoder().decode(TunnelStatus.self, from: data),
              status.running, !status.peers.isEmpty else { return }

        let worst = status.peers.map { $0.handshakeAgeSec }.max() ?? -1
        let stale = worst < 0 || worst > staleThresholdSec
        guard stale else { awaitingDDNS = nil; return }

        let now = Int64(Date().timeIntervalSince1970)
        var switches = (defaults?.array(forKey: "failoverSwitchTimes") as? [Int64]) ?? []
        switches = switches.filter { now - $0 <= windowSec }
        defaults?.set(switches, forKey: "failoverSwitchTimes")
        guard switches.count < maxSwitchesPerWindow else { hold("budget exhausted"); return }

        // Step 1: DDNS recovery first — re-resolve hostnames, then give the
        // handshake one grace window before considering a switch.
        if awaitingDDNS == nil {
            var err: NSError?
            let ok = MobileRefreshEndpoint(&err)
            awaitingDDNS = Date()
            write("ddns refresh attempted (ok=\(ok)) \(err?.localizedDescription ?? "")")
            return
        }
        if let since = awaitingDDNS, Int64(Date().timeIntervalSince(since)) < ddnsGraceSec {
            return
        }
        awaitingDDNS = nil

        // Step 2: still unhealthy after the DDNS window -> fail over via IPC
        // (interface stays up; no stop/start gap).
        let idx = defaults?.integer(forKey: "failoverIndex") ?? 0
        guard idx < fallbacks.count else { hold("no candidates left"); return }
        var err: NSError?
        let ok = MobileApplyConfig(fallbacks[idx], &err)
        defaults?.set(idx + 1, forKey: "failoverIndex")
        if ok {
            switches.append(now)
            defaults?.set(switches, forKey: "failoverSwitchTimes")
            write("switched to fallback \(idx + 1) at \(Date())")
        } else {
            hold("apply failed for fallback \(idx + 1): \(err?.localizedDescription ?? "unknown")")
        }
    }

    private func hold(_ reason: String) {
        write("HOLD: \(reason)")
    }

    private func write(_ event: String) {
        defaults?.set(event, forKey: "lastFailoverEvent")
        defaults?.set(Date().timeIntervalSince1970, forKey: "lastFailoverEventTime")
        NSLog("TunBridge failover: %@", event)
    }
}
