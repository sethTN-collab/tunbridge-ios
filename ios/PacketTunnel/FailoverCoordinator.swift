import Foundation
import NetworkExtension
import TunBridgeCore

/// Swift-side DDNS recovery + fail-over + fail-back for TunBridge (option B).
///
/// Design lessons applied from the reviewed Android implementation:
/// - never stop the tunnel: switches go through MobileApplyConfig (IPC set),
///   so the utun interface stays up — no stop/start plaintext gap
/// - DDNS refresh (MobileRefreshEndpoint) is attempted BEFORE failing over;
///   MobileApplyConfig also re-resolves hostnames at apply time (Go side)
/// - per-switch budget (max 3 per 6h, shared by fail-forward AND fail-back
///   attempts), persisted in the app group — bounds worst-case flapping
/// - HOLD (keep current tunnel + record reason) when no candidate remains —
///   never stop-all
/// - manual user actions cancel pending switches via a generation counter
/// - fail-back: while healthy on a fallback, after a hold-down (30 min) try
///   the primary config once; verify a fresh handshake within one grace
///   window, else return to the fallback. Hysteresis = hold-down + budget.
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
    private let holdDownSec: Int64 = 30 * 60    // min time on a fallback before fail-back attempt
    private let failbackGraceSec: Int64 = 45    // verify primary handshake within this window

    private var primaryConfig = ""
    private var fallbacks: [String] = []
    private var enabled = false
    private var startGeneration = 0
    private var awaitingDDNS: Date?

    // fail-over / fail-back state machine
    private var activeFallbackIndex: Int?       // nil = primary config is active
    private var fallbackSince: Date?            // when the current fallback was applied
    private var pendingFailbackSince: Date?     // primary applied, verifying handshake

    // repeated-event write throttle (avoid defaults/NSLog spam every 10s tick)
    private var lastEvent = ""
    private var lastEventTime: Date?

    func start(primaryConfig: String, fallbackConfigs: [String], enabled: Bool) {
        stop()
        self.primaryConfig = primaryConfig
        fallbacks = fallbackConfigs
        self.enabled = enabled && !fallbackConfigs.isEmpty
        startGeneration = defaults?.integer(forKey: "failoverGeneration") ?? 0
        defaults?.set(0, forKey: "failoverIndex")
        awaitingDDNS = nil
        activeFallbackIndex = nil
        fallbackSince = nil
        pendingFailbackSince = nil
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
        pendingFailbackSince = nil
    }

    private func tick() {
        guard enabled else { return }
        // user action since we started? abort any pending switch
        let gen = defaults?.integer(forKey: "failoverGeneration") ?? 0
        guard gen == startGeneration else { hold("cancelled: user action"); return }

        let raw = MobileStatusJSON()
        guard let data = raw.data(using: .utf8),
              let status = try? JSONDecoder().decode(TunnelStatus.self, from: data),
              status.running, !status.peers.isEmpty else { return }

        let worst = status.peers.map { $0.handshakeAgeSec }.max() ?? -1
        let stale = worst < 0 || worst > staleThresholdSec
        let now = Int64(Date().timeIntervalSince1970)

        var switches = (defaults?.array(forKey: "failoverSwitchTimes") as? [Int64]) ?? []
        switches = switches.filter { now - $0 <= windowSec }
        defaults?.set(switches, forKey: "failoverSwitchTimes")
        let budgetLeft = switches.count < maxSwitchesPerWindow
        func spend() {
            switches.append(now)
            defaults?.set(switches, forKey: "failoverSwitchTimes")
        }

        // STATE: verifying a fail-back attempt (primary config applied)
        if let pending = pendingFailbackSince {
            guard Int64(Date().timeIntervalSince(pending)) >= failbackGraceSec else { return }
            pendingFailbackSince = nil
            if !stale {
                activeFallbackIndex = nil
                fallbackSince = nil
                write("fail-back complete: primary healthy again")
            } else {
                // primary still down: return to the fallback we came from
                let idx = activeFallbackIndex ?? 0
                var err: NSError?
                let ok = MobileApplyConfig(fallbacks[idx], &err)
                fallbackSince = Date()
                if ok {
                    write("fail-back failed: primary still down; returned to fallback \(idx + 1)")
                } else {
                    hold("fail-back failed and return to fallback \(idx + 1) failed: \(err?.localizedDescription ?? "unknown")")
                }
            }
            return
        }

        // STATE: on primary — fail forward if unhealthy
        if activeFallbackIndex == nil {
            guard stale else { awaitingDDNS = nil; return }
            guard budgetLeft else { hold("budget exhausted"); return }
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
            let idx = defaults?.integer(forKey: "failoverIndex") ?? 0
            guard idx < fallbacks.count else { hold("no candidates left"); return }
            var err: NSError?
            let ok = MobileApplyConfig(fallbacks[idx], &err)
            defaults?.set(idx + 1, forKey: "failoverIndex")
            if ok {
                spend()
                activeFallbackIndex = idx
                fallbackSince = Date()
                write("switched to fallback \(idx + 1) at \(Date())")
            } else {
                hold("apply failed for fallback \(idx + 1): \(err?.localizedDescription ?? "unknown")")
            }
            return
        }

        // STATE: on a fallback
        let idx = activeFallbackIndex!
        if stale {
            // current fallback unhealthy: DDNS refresh, then fail FORWARD
            guard budgetLeft else { hold("budget exhausted"); return }
            if awaitingDDNS == nil {
                var err: NSError?
                let ok = MobileRefreshEndpoint(&err)
                awaitingDDNS = Date()
                write("ddns refresh attempted on fallback \(idx + 1) (ok=\(ok)) \(err?.localizedDescription ?? "")")
                return
            }
            if let since = awaitingDDNS, Int64(Date().timeIntervalSince(since)) < ddnsGraceSec {
                return
            }
            awaitingDDNS = nil
            let next = idx + 1
            guard next < fallbacks.count else { hold("no candidates left"); return }
            var err: NSError?
            let ok = MobileApplyConfig(fallbacks[next], &err)
            defaults?.set(next + 1, forKey: "failoverIndex")
            if ok {
                spend()
                activeFallbackIndex = next
                fallbackSince = Date()
                write("fallback \(idx + 1) unhealthy; switched to fallback \(next + 1)")
            } else {
                hold("apply failed for fallback \(next + 1): \(err?.localizedDescription ?? "unknown")")
            }
            return
        }
        awaitingDDNS = nil

        // healthy on fallback — consider fail-back after the hold-down
        guard let since = fallbackSince,
              Int64(Date().timeIntervalSince(since)) >= holdDownSec else { return }
        guard budgetLeft else { return } // stay on fallback until budget recovers
        var err: NSError?
        let ok = MobileApplyConfig(primaryConfig, &err)
        if ok {
            spend()
            pendingFailbackSince = Date()
            write("fail-back attempt: primary config applied, verifying handshake")
        } else {
            fallbackSince = Date() // retry only after another full hold-down
            write("fail-back apply failed: \(err?.localizedDescription ?? "unknown"); retrying after hold-down")
        }
    }

    private func hold(_ reason: String) {
        write("HOLD: \(reason)")
    }

    private func write(_ event: String) {
        if event == lastEvent, let t = lastEventTime, Date().timeIntervalSince(t) < 300 {
            return
        }
        lastEvent = event
        lastEventTime = Date()
        defaults?.set(event, forKey: "lastFailoverEvent")
        defaults?.set(Date().timeIntervalSince1970, forKey: "lastFailoverEventTime")
        NSLog("TunBridge failover: %@", event)
    }
}
