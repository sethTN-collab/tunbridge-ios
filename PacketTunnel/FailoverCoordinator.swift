import Foundation
import NetworkExtension
import TunBridgeCore

/// Swift-side DDNS recovery + fail-over + fail-back for TunBridge.
///
/// Revised after rigorous review round 1 (REVIEW-round1.md). Key changes:
/// - Health check respects WireGuard's rekey cadence (RekeyAfterTime=120s,
///   verified in engine source): stale threshold 180s, never-handshook grace
///   90s after start/switch, 3 consecutive stale ticks required, any-peer
///   semantics, and rx-progress overrides staleness (proof of life).
/// - Fail-back verification latches on a handshake timestamp AFTER the apply
///   (absolute lastHandshakeTimeSec from StatusJSON), not an age sample.
/// - Budget (shared 3-per-6h pool, Ben's call) is spent ONLY on confirmed
///   switches; failed attempts and reverts are free; fail-back retries are
///   capped at 2 per episode, then fail-back disarms until the next
///   forward fail-over or tunnel restart (eliminates budget starvation).
/// - failover cursor is in-memory, reset on return to primary, advanced only
///   on successful apply.
/// - Generation mismatch cancels in-flight work and RE-ARMS (no permanent
///   disable); engine faults are surfaced and recovery is attempted;
///   start/stop are queue-confined (no data race); error text is reduced to
///   fixed categories before persisting; nil app-group suite fails closed.
/// - In-session timers use the monotonic clock; wall clock is used only for
///   the persisted budget window (with negative-delta clamping).
private struct PeerStatus: Decodable {
    let endpoint: String
    let handshakeAgeSec: Int64
    let lastHandshakeTimeSec: Int64
    let rxBytes: Int64
    let txBytes: Int64
}
private struct TunnelStatus: Decodable {
    let running: Bool
    let name: String?
    let error: String?
    let peers: [PeerStatus]
}

final class FailoverCoordinator {
    static let shared = FailoverCoordinator()

    // R4: macOS sysex runs as root — read the console user's app-group container
    private let defaults = ConfigStore.sharedDefaults()
    private let queue = DispatchQueue(label: "com.sethtn.tunbridge.failover")
    private var timer: DispatchSourceTimer?

    // Health timing (see header). 180s > RekeyAfterTime(120s) + margin.
    // Ben 2026-12-22: the tunables below are USER-SETTABLE via the app settings UI
    // (app-group defaults, read fresh each tick); the constants here are only the
    // fallback defaults used when no value was ever written.
    private let neverHandshookGraceSec: Int64 = 90
    private let sustainedStaleTicksRequired = 3
    private let rxProgressWindowSec: Int64 = 60
    private let ddnsGraceSec: Int64 = 15
    private let failbackGraceSec: Int64 = 60

    /// Reads a user-settable int from the app-group defaults, clamped to [lo, hi].
    private func intSetting(_ key: String, _ def: Int64, _ lo: Int64, _ hi: Int64) -> Int64 {
        guard let d = defaults, d.object(forKey: key) != nil else { return def }
        return max(lo, min(hi, Int64(d.integer(forKey: key))))
    }

    private var primaryConfig = ""
    private var fallbacks: [String] = []
    private var enabled = false
    private var startGeneration = 0

    // all mutable state below is confined to `queue` (start/stop sync onto it)
    private var awaitingDDNSMono: UInt64?
    private var activeFallbackIndex: Int?       // nil = primary config is active
    private var fallbackSinceMono: UInt64?
    private var pendingFailbackApplyWallTs: Int64?  // wall ts of the primary apply
    private var pendingFailbackSinceMono: UInt64?
    private var failbackAttemptsThisEpisode = 0
    private var failbackDisarmed = false
    private var nextFallbackIdx = 0             // in-memory cursor (review H-4)
    private var consecutiveStaleTicks = 0
    private var lastConfigChangeMono: UInt64 = 0 // start or last apply (never-handshook grace anchor)
    private var lastRxTotal: Int64 = 0
    private var lastRxChangeMono: UInt64 = 0
    private var lastTxTotal: Int64 = 0
    private var lastTxChangeMono: UInt64 = 0
    private var lastRecoveryAttemptMono: UInt64 = 0
    private var consecutiveFaults = 0
    private var candidateFailures: [Int: Int] = [:]
    private var txAtFailbackApply: Int64 = 0 // R3: -1 = baseline not yet settled (post-apply)
    private var primaryKeepaliveSec: Int64 = 0 // R3: PersistentKeepalive of the primary config

    // repeated-event write throttle
    private var lastEvent = ""
    private var lastEventMono: UInt64 = 0

    private static func configInfo(_ config: String) -> ConfigInfo? {
        guard let data = MobileConfigInfoJSON(config).data(using: .utf8),
              let info = try? JSONDecoder().decode(ConfigInfo.self, from: data) else { return nil }
        return info
    }

    private static func mono() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    private static func monoSec(_ ns: UInt64) -> Int64 { Int64(ns / 1_000_000_000) }

    // MARK: start/stop (queue-confined; review H-9)

    func start(primaryConfig: String, fallbackConfigs: [String], enabled: Bool) {
        queue.sync { self._start(primaryConfig: primaryConfig, fallbackConfigs: fallbackConfigs, enabled: enabled) }
    }

    private func _start(primaryConfig: String, fallbackConfigs: [String], enabled: Bool) {
        _stop()
        // review SW-10: a nil app-group suite must fail CLOSED and visibly,
        // not silently no-op every safety control.
        guard defaults != nil else {
            NSLog("TunBridge failover: app-group suite unavailable — fail-over DISABLED (provisioning error)")
            self.enabled = false
            return
        }
        self.primaryConfig = primaryConfig
        fallbacks = fallbackConfigs
        self.enabled = enabled && !fallbackConfigs.isEmpty
        primaryKeepaliveSec = Int64(parseInterface(primaryConfig).keepalive)
        // R3 (N-2/F-5): NE settings (addressing/routes/DNS) are installed once from
        // the primary and are NOT re-derived on switch — require every fallback to
        // share the primary's shape (address/DNS/AllowedIPs) or disable fail-over,
        // fail closed with a visible event.
        if self.enabled, let pInfo = Self.configInfo(primaryConfig) {
            for fb in fallbacks {
                guard let fInfo = Self.configInfo(fb),
                      Set(fInfo.address.map { $0.lowercased() }) == Set(pInfo.address.map { $0.lowercased() }),
                      Set(fInfo.dns.map { $0.lowercased() }) == Set(pInfo.dns.map { $0.lowercased() }),
                      Set(fInfo.peers.flatMap { $0.allowedIPs }.map { $0.lowercased() })
                        == Set(pInfo.peers.flatMap { $0.allowedIPs }.map { $0.lowercased() })
                else {
                    self.enabled = false
                    write("fallback config shape differs from primary (address/dns/routes): fail-over DISABLED")
                    return
                }
            }
        }
        startGeneration = defaults?.integer(forKey: "failoverGeneration") ?? 0
        awaitingDDNSMono = nil
        activeFallbackIndex = nil
        fallbackSinceMono = nil
        pendingFailbackApplyWallTs = nil
        pendingFailbackSinceMono = nil
        failbackAttemptsThisEpisode = 0
        failbackDisarmed = false
        nextFallbackIdx = 0
        consecutiveStaleTicks = 0
        lastConfigChangeMono = Self.mono()
        lastRxTotal = 0
        lastRxChangeMono = Self.mono()
        lastTxTotal = 0
        lastTxChangeMono = Self.mono()
        consecutiveFaults = 0
        candidateFailures = [:]
        guard self.enabled else { return }
        let tickSec = intSetting("failoverTickSec", 10, 5, 60)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .seconds(Int(tickSec)), repeating: .seconds(Int(tickSec)))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    func stop() {
        queue.sync { self._stop() }
    }

    private func _stop() {
        timer?.cancel()
        timer = nil
        enabled = false
        awaitingDDNSMono = nil
        activeFallbackIndex = nil
        fallbackSinceMono = nil
        pendingFailbackApplyWallTs = nil
        pendingFailbackSinceMono = nil
        failbackAttemptsThisEpisode = 0
        failbackDisarmed = false
        nextFallbackIdx = 0
        consecutiveStaleTicks = 0
        primaryKeepaliveSec = 0
    }

    // MARK: tick

    private func tick() {
        guard enabled else { return }
        let nowMono = Self.mono()
        let nowWall = Int64(Date().timeIntervalSince1970)

        // User-settable automation variables (Ben 2026-12-22), read fresh each tick so
        // changes in the app UI apply without a tunnel restart.
        let staleThresholdSec = intSetting("failoverStaleThresholdSec", 180, 60, 3600)
        let maxSwitchesPerWindow = Int(intSetting("failoverMaxSwitches", 3, 1, 10))
        let windowSec = intSetting("failoverWindowHours", 6, 1, 168) * 3600
        let holdDownSec = intSetting("failoverHoldDownMinutes", 30, 5, 1440) * 60
        let maxFailbackAttemptsPerEpisode = Int(intSetting("failoverMaxAttempts", 2, 1, 10))
        let ddnsEnabled = defaults?.bool(forKey: "ddnsRecoveryEnabled") ?? true

        // User action since start? Cancel in-flight work and RE-ARM (review H-10/F-05).
        // R2-5: if a fail-back verify was in flight, the engine runs the PRIMARY —
        // model that reality and rewind the cursor to the known-good fallback.
        let gen = defaults?.integer(forKey: "failoverGeneration") ?? 0
        if gen != startGeneration {
            if pendingFailbackApplyWallTs != nil, let idx = activeFallbackIndex {
                activeFallbackIndex = nil
                nextFallbackIdx = idx
            }
            awaitingDDNSMono = nil
            pendingFailbackApplyWallTs = nil
            pendingFailbackSinceMono = nil
            startGeneration = gen
            write("user action: in-flight switch cancelled, fail-over re-armed")
            return
        }

        let raw = MobileStatusJSON()
        guard let data = raw.data(using: .utf8),
              let status = try? JSONDecoder().decode(TunnelStatus.self, from: data) else {
            write("engine fault: status unreadable")
            return
        }

        // Engine fault handling (review H-11/SW-9/F-06): never silently return.
        if !status.running || status.error != nil || status.peers.isEmpty {
            handleEngineFault(status, nowMono)
            return
        }

        // rx/tx progress tracking. R2-1 (5/5 models): an IDLE healthy tunnel is not
        // stale — WireGuard only handshakes when traffic flows, so handshake age
        // grows without bound and rx stays flat on a healthy idle link. Staleness
        // requires evidence of attempted egress: tx advancing while rx stays flat.
        let rxTotal = status.peers.reduce(Int64(0)) { $0 + $1.rxBytes }
        let txTotal = status.peers.reduce(Int64(0)) { $0 + $1.txBytes }
        if rxTotal != lastRxTotal {
            lastRxTotal = rxTotal
            lastRxChangeMono = nowMono
        }
        if txTotal != lastTxTotal {
            lastTxTotal = txTotal
            lastTxChangeMono = nowMono
        }
        let rxFresh = Self.monoSec(nowMono - lastRxChangeMono) <= rxProgressWindowSec
        let txActive = Self.monoSec(nowMono - lastTxChangeMono) <= rxProgressWindowSec
        consecutiveFaults = 0 // healthy status read

        // Per-peer staleness, any-peer semantics (review: max() masked never-handshook peers).
        // A peer is stale if its handshake is older than the rekey-aware threshold,
        // or it never handshook and the post-start/switch grace has elapsed.
        let sinceConfigChange = Self.monoSec(nowMono - lastConfigChangeMono)
        let anyPeerStale = status.peers.contains { p in
            if p.lastHandshakeTimeSec <= 0 {
                return sinceConfigChange > neverHandshookGraceSec
            }
            return p.handshakeAgeSec > staleThresholdSec
        }
        // rx progress within the window is proof of life; tx inactivity means the
        // device is idle — idle is "unknown", never stale (review R2-1). R3 (N1):
        // with PersistentKeepalive > 0 a HEALTHY tunnel handshakes every keepalive
        // interval regardless of traffic, so handshake age alone proves death — the
        // tx-demand gate alone would go blind to a dead endpoint once the session
        // rejects (tx cannot advance without a session).
        let staleNow = anyPeerStale && !rxFresh && (txActive || primaryKeepaliveSec > 0)

        if staleNow {
            consecutiveStaleTicks += 1
        } else {
            consecutiveStaleTicks = 0
            awaitingDDNSMono = nil
        }
        let stale = consecutiveStaleTicks >= sustainedStaleTicksRequired

        // Budget: shared pool, wall-clock window with negative-delta clamping.
        var switches = (defaults?.array(forKey: "failoverSwitchTimes") as? [Int64]) ?? []
        switches = switches.filter { max(0, nowWall - $0) <= windowSec }
        defaults?.set(switches, forKey: "failoverSwitchTimes")
        let budgetLeft = switches.count < maxSwitchesPerWindow
        func spend() {
            switches.append(nowWall)
            defaults?.set(switches, forKey: "failoverSwitchTimes")
        }

        // STATE: verifying a fail-back attempt (primary applied, awaiting handshake).
        if let applyTs = pendingFailbackApplyWallTs, let sinceMono = pendingFailbackSinceMono {
            // Success latches on ANY peer handshaking at/after the apply instant
            // (review H-1: age-at-check sampling could never confirm).
            let handshookAfterApply = status.peers.contains { $0.lastHandshakeTimeSec >= applyTs && $0.lastHandshakeTimeSec > 0 }
            if handshookAfterApply {
                pendingFailbackApplyWallTs = nil
                pendingFailbackSinceMono = nil
                activeFallbackIndex = nil
                fallbackSinceMono = nil
                nextFallbackIdx = 0
                failbackAttemptsThisEpisode = 0
                lastConfigChangeMono = nowMono
                consecutiveStaleTicks = 0
                spend() // confirmed switch: shared budget charge
                write("fail-back complete: primary handshake confirmed after apply")
                return
            }
            if txAtFailbackApply < 0 {
                // R3 (N-1/F-1): the baseline must be sampled from the POST-apply
                // peer set — replace_peers resets the tx counters, so a pre-apply
                // baseline compared counters across two different configs.
                txAtFailbackApply = txTotal
                return
            }
            if Self.monoSec(nowMono - sinceMono) < failbackGraceSec {
                return // still inside the verification window
            }
            // R2-1: on an IDLE device no handshake occurs within the window even when
            // the primary is healthy (WireGuard handshakes only on traffic). If no tx
            // was attempted during the window the result is INCONCLUSIVE — defer
            // without counting an attempt or reverting.
            if txTotal == txAtFailbackApply {
                // R3 (F-2/N-2/F1): the apply SUCCEEDED — the engine runs the PRIMARY
                // now. Model that reality: stay on the primary, rewind the cursor to
                // the known-good fallback so a dead primary fails back over to it, and
                // count the deferral against the episode cap so an idle device cannot
                // re-apply the primary every hold-down forever (F1b).
                pendingFailbackApplyWallTs = nil
                pendingFailbackSinceMono = nil
                let idx = activeFallbackIndex ?? 0
                activeFallbackIndex = nil
                fallbackSinceMono = nil
                nextFallbackIdx = idx
                failbackAttemptsThisEpisode += 1
                if failbackAttemptsThisEpisode >= maxFailbackAttemptsPerEpisode {
                    failbackDisarmed = true
                    write("fail-back unverifiable on idle device twice: disarmed until next fail-over or restart")
                } else {
                    write("fail-back verify inconclusive (device idle): kept primary, cursor rewound to fallback \(idx + 1)")
                }
                return
            }
            // Grace expired with traffic attempted but no post-apply handshake: revert.
            pendingFailbackApplyWallTs = nil
            pendingFailbackSinceMono = nil
            let idx = activeFallbackIndex ?? 0
            var err: NSError?
            let ok = MobileApplyConfig(fallbacks[idx], &err)
            lastConfigChangeMono = nowMono
            consecutiveStaleTicks = 0
            if ok {
                fallbackSinceMono = nowMono
                failbackAttemptsThisEpisode += 1
                if failbackAttemptsThisEpisode >= maxFailbackAttemptsPerEpisode {
                    // Retry cap (review H-5): disarm fail-back for this episode so
                    // a dead primary cannot drain the shared budget forever.
                    failbackDisarmed = true
                    write("fail-back failed twice: disarmed until next fail-over or restart (primary still down)")
                } else {
                    write("fail-back failed: primary still down; returned to fallback \(idx + 1), retry after hold-down")
                }
            } else {
                // Revert apply failed: the engine still runs the primary config
                // (curConfig). Model reality and REWIND the cursor to the known-good
                // fallback (review R2-5: otherwise it is skipped forever).
                activeFallbackIndex = nil
                fallbackSinceMono = nil
                nextFallbackIdx = idx
                write("fail-back revert apply failed: engine still on primary; cursor rewound to fallback \(idx + 1)")
            }
            return
        }

        // STATE: on primary — fail forward if unhealthy.
        if activeFallbackIndex == nil {
            guard stale else { return }
            guard budgetLeft else { hold("budget exhausted"); return }
            if awaitingDDNSMono == nil {
                awaitingDDNSMono = nowMono
                if ddnsEnabled {
                    var err: NSError?
                    _ = MobileRefreshEndpoint(&err)
                    write("ddns refresh attempted before fail-over")
                } else {
                    write("ddns recovery disabled in settings; skipping endpoint refresh")
                }
                return
            }
            if Self.monoSec(nowMono - awaitingDDNSMono!) < ddnsGraceSec { return }
            awaitingDDNSMono = nil
            let idx = nextFallbackIdx
            guard idx < fallbacks.count else { hold("no candidates left"); return }
            var err: NSError?
            let ok = MobileApplyConfig(fallbacks[idx], &err)
            if ok {
                spend() // confirmed switch
                candidateFailures[idx] = 0
                activeFallbackIndex = idx
                fallbackSinceMono = nowMono
                nextFallbackIdx = idx + 1
                failbackAttemptsThisEpisode = 0
                failbackDisarmed = false
                lastConfigChangeMono = nowMono
                consecutiveStaleTicks = 0
                write("switched to fallback \(idx + 1)")
            } else {
                // R2-8: a permanently-failing candidate must not block later ones.
                // Failed apply does NOT spend; after 2 failures skip the candidate.
                candidateFailures[idx] = (candidateFailures[idx] ?? 0) + 1
                if (candidateFailures[idx] ?? 0) >= 2 {
                    nextFallbackIdx = idx + 1
                    write("fallback \(idx + 1) failed twice: skipping candidate")
                } else {
                    hold("apply failed for fallback \(idx + 1)")
                }
            }
            return
        }

        // STATE: on a fallback.
        let idx = activeFallbackIndex!
        if stale {
            guard budgetLeft else { hold("budget exhausted"); return }
            if awaitingDDNSMono == nil {
                awaitingDDNSMono = nowMono
                if ddnsEnabled {
                    var err: NSError?
                    _ = MobileRefreshEndpoint(&err)
                    write("ddns refresh attempted on fallback \(idx + 1)")
                } else {
                    write("ddns recovery disabled in settings; skipping endpoint refresh")
                }
                return
            }
            if Self.monoSec(nowMono - awaitingDDNSMono!) < ddnsGraceSec { return }
            awaitingDDNSMono = nil
            let next = max(nextFallbackIdx, idx + 1) // R3 (N-5/F-4): honor the skip cursor, not just idx+1
            guard next < fallbacks.count else { hold("no candidates left"); return }
            var err: NSError?
            let ok = MobileApplyConfig(fallbacks[next], &err)
            if ok {
                spend()
                candidateFailures[next] = 0
                activeFallbackIndex = next
                fallbackSinceMono = nowMono
                nextFallbackIdx = next + 1
                lastConfigChangeMono = nowMono
                consecutiveStaleTicks = 0
                write("fallback \(idx + 1) unhealthy; switched to fallback \(next + 1)")
            } else {
                candidateFailures[next] = (candidateFailures[next] ?? 0) + 1
                if (candidateFailures[next] ?? 0) >= 2 {
                    nextFallbackIdx = next + 1
                    write("fallback \(next + 1) failed twice: skipping candidate")
                } else {
                    hold("apply failed for fallback \(next + 1)")
                }
            }
            return
        }
        awaitingDDNSMono = nil

        // Healthy on fallback — consider fail-back after the hold-down.
        guard !failbackDisarmed,
              let since = fallbackSinceMono,
              Self.monoSec(nowMono - since) >= holdDownSec,
              budgetLeft else { return }
        var err: NSError?
        let ok = MobileApplyConfig(primaryConfig, &err)
        lastConfigChangeMono = nowMono
        consecutiveStaleTicks = 0
        if ok {
            // Attempt itself is NOT charged; only a confirmed fail-back spends.
            // R2-15: capture the apply timestamp AFTER the apply returns (the Go
            // call re-resolves endpoints, so tick-entry time would predate it).
            pendingFailbackApplyWallTs = Int64(Date().timeIntervalSince1970)
            pendingFailbackSinceMono = nowMono
            txAtFailbackApply = -1 // R3: settle the baseline on the first post-apply tick
            write("fail-back attempt: primary applied, verifying post-apply handshake")
        } else {
            // Apply failed: engine untouched (Go validates before IpcSet). Retry
            // after another hold-down; attempts cap still applies via the verify path.
            fallbackSinceMono = nowMono
            failbackAttemptsThisEpisode += 1
            if failbackAttemptsThisEpisode >= maxFailbackAttemptsPerEpisode {
                failbackDisarmed = true
                write("fail-back apply failed twice: disarmed until next fail-over or restart")
            } else {
                write("fail-back apply failed: retrying after hold-down")
            }
        }
    }

    // MARK: engine fault (review H-11)

    private func handleEngineFault(_ status: TunnelStatus, _ nowMono: UInt64) {
        consecutiveFaults += 1
        if !status.running {
            // dev == nil: IPC cannot recover this; the app must restart the tunnel.
            write("engine not running: restart the tunnel from the app")
            return
        }
        // R2-6: never run recovery while a fail-back verify is in flight — the
        // re-apply would silently undo the attempt and the stale pending state
        // would latch a phantom "fail-back complete" on the next healthy tick.
        if pendingFailbackApplyWallTs != nil {
            if let idx = activeFallbackIndex {
                activeFallbackIndex = nil
                nextFallbackIdx = idx
            }
            pendingFailbackApplyWallTs = nil
            pendingFailbackSinceMono = nil
            write("engine fault during fail-back verify: attempt aborted, state reconciled")
            return
        }
        // Require 2 consecutive faults before recovering: a transient IpcGet
        // hiccup must not destroy peer state via replace_peers every minute.
        guard consecutiveFaults >= 2 else {
            write("engine fault: status dump unusable (waiting for confirmation)")
            return
        }
        // Running but the dump is unusable (IpcGet error / no peers): attempt a
        // bounded recovery by re-applying the config we believe is active.
        write("engine fault: status dump unusable; attempting config re-apply")
        guard Self.monoSec(nowMono - lastRecoveryAttemptMono) >= 60 else { return }
        lastRecoveryAttemptMono = nowMono
        let config = activeFallbackIndex.map { fallbacks[$0] } ?? primaryConfig
        var err: NSError?
        let ok = MobileApplyConfig(config, &err)
        lastConfigChangeMono = nowMono
        consecutiveStaleTicks = 0
        if ok {
            write("engine fault recovery: config re-applied")
        } else {
            write("engine fault recovery failed: restart the tunnel from the app")
        }
    }

    // MARK: events (fixed categories only — review H-13/SW-5: never persist raw error text)

    private func hold(_ reason: String) {
        write("HOLD: \(reason)")
    }

    private func write(_ event: String) {
        let nowMono = Self.mono()
        if event == lastEvent && Self.monoSec(nowMono - lastEventMono) < 300 {
            return
        }
        lastEvent = event
        lastEventMono = nowMono
        defaults?.set(event, forKey: "lastFailoverEvent")
        defaults?.set(Date().timeIntervalSince1970, forKey: "lastFailoverEventTime")
        // R4: the app (user context) cannot see the root sysex's defaults container on macOS —
        // mirror the event into the shared keychain access group so the UI can display it.
        _ = ConfigStore.save(event, forKey: "lastFailoverEvent")
        NSLog("TunBridge failover: %@", event)
    }
}
