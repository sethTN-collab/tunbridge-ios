# TunBridge security review — Round 2 synthesis (2026-12-22)

5/5 models re-reviewed the fixed code (inline-pasted). Round-1 scorecard: 13 of 15 targeted
fixes confirmed FIXED; C-2 (health signal) and H-2/H-3 (NE settings) PARTIAL with new residuals.
Full per-model reports in session transcript; this file is the deduped convergent list.

## Convergent round-2 findings (model agreement)

| # | Finding | Severity | Models |
|---|---------|----------|--------|
| R2-1 | Idle healthy tunnels still false-stale: handshake age grows unbounded when idle (no keepalive), rx flat → phantom fail-over drains shared budget overnight. Fix: gate staleness on tx-demand (tx advanced AND rx flat AND old handshake); no-tx-no-rx = idle/unknown, not stale. Fail-back verify on idle = inconclusive → defer, don't count attempt | HIGH (deepseek CRITICAL) | 5/5 |
| R2-2 | IPv6 leak for v4-only configs: ipv6Settings only set when config has v6 address → dual-stack networks bypass tunnel. Fix: always install ipv6Settings; v4-only → dummy ULA + ::/0 blackhole route | HIGH | 4/4 |
| R2-3 | parseInterface fragile: CRLF not stripped (.whitespaces ≠ \r), repeated Address/DNS keys overwrite (multi-line wg-quick style loses v4 → total v4 leak), buildSettings not fail-closed. Fix: whitespacesAndNewlines, append not assign, strip comments, prefer Go-parsed ConfigInfo values, fail closed when no address/routes/DNS | HIGH (deepseek CRITICAL for CRLF) | 3/3 + go-parse suggestion |
| R2-4 | Android failed fail-back attempts still recordFailover (cap bounds attempts, not charges) → dead origin drains shared pool. Fix: skip recordFailover when p.isFailback | HIGH | 4/4 |
| R2-5 | Verify-cancel divergence: generation bump or revert-apply-failure during fail-back verify leaves model vs engine inconsistent + cursor not rewound → stranded on dead primary with "no candidates left". Fix: on any verify cancellation set activeFallbackIndex=nil AND rewind nextFallbackIdx to the active fallback | HIGH | 3/3 |
| R2-6 | Engine-fault recovery during verify window re-applies fallback but leaves pendingFailback set → next tick latches phantom "fail-back complete" + wrong charge. Fix: clear pending verify state in handleEngineFault / skip recovery during verify; require 2 consecutive faults before recovery | HIGH (flash) | 2/2 |
| R2-7 | Keychain migration missing: pre-fix defaults-stored configs never migrated → after app update fail-over silently disabled (fallbacks empty). Fix: one-time migration in managers + extension event when failoverEnabled but no fallbacks | HIGH (glm) | 2/2 |
| R2-8 | Permanently-failing candidate retried forever (no per-candidate failure counter) blocks later candidates during DNS outage. Fix: per-candidate failure counter, skip after 2 | HIGH (ux) | 1 (+related) |
| R2-9 | Forward cursor never wraps: last fallback death = permanent HOLD despite working alternatives. Fix: wrap once per episode with budget gating | MEDIUM (glm) | 1 |
| R2-10 | DNS conditional: no DNS= in config → dnsSettings nil → DNS leak (split tunnel) or hairpin drop (full tunnel). Fix: fail-closed with clear error when no DNS servers | MEDIUM | 2-3 |
| R2-11 | Android network-change re-arm gate bug: two separate clock reads + strict `<` gate can permanently block fail-back after any network change. Fix: single timestamp + `<=` | MEDIUM (ux) | 1 (verified by main agent as real) |
| R2-12 | Eligibility mismatch permanently disarms instead of deferring (Android). Fix: defer like cooldown path | MEDIUM | 2/2 |
| R2-13 | ConfigStore: delete-then-add loses config on add failure; probe race (duplicate item → nil → fail-closed start); no lock on cachedAccessGroup. Fix: SecItemUpdate upsert, NSLock, duplicate-as-success | MEDIUM | 4/4 |
| R2-14 | RefreshEndpoint changed-detection still compares vs raw hostname → IpcSet every refresh (comment claims cache-based). Fix: compare chosen vs lastResolved cache | LOW | 4/4 |
| R2-15 | Minor: tunnelRemoteAddress includes port; iOS proto missing serverAddress; engine left running if setTunnelNetworkSettings fails (no MobileStopTunnel); applyTs captured at tick entry not after apply; sequential per-peer DNS timeouts multiply (shared 3s budget); skip unresolvable peers instead of all-or-nothing | LOW/MEDIUM | various |
| R2-16 | Still open from round 1: shared app-group suite across iOS/macOS apps (Apple-Silicon side-by-side crosstalk); AfterFirstUnlock blocks pre-unlock always-on start (document tradeoff); private/CGNAT DDNS answers accepted (Ben's own endpoints are private — accepted by design); Android failback Room persistence; ticker while armed | OPEN | — |

## Fix batch implemented after this synthesis (see git log)
R2-1 (tx-demand gating + idle-inconclusive verify defer), R2-2 (IPv6 blackhole), R2-3 (parser
hardening + fail-closed buildSettings + Go-parsed preference), R2-4 (Android charge skip),
R2-5 (verify-cancel modeling + cursor rewind), R2-6 (fault/verify interaction + 2-fault threshold),
R2-7 (Keychain migration), R2-8 (candidate failure counter), R2-11 (Android gate fix),
R2-12 (eligibility defer), R2-13 (ConfigStore upsert+lock), R2-14 (cache-based changed-detection),
R2-15 (remote-address host-only, iOS serverAddress, StopTunnel on settings failure, applyTs after
apply, shared DNS budget). Deferred with rationale: R2-9/R2-10/R2-16 items.
