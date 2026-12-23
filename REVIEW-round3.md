# TunBridge security review — Round 3 synthesis (2026-12-22)

5/5 reviewers re-reviewed the round-2 fix batch from inline-pasted source (~305 KB per agent:
round-1/2 syntheses + full iOS/macOS source @ c08d3d5 + failover-relevant Android source @
15ed471 + both fix-commit diffs). Subagents had no file access, per the established pattern.
Main agent independently re-verified every CRITICAL/HIGH finding below against the repo source
(file:line quoted) before writing this file. Reviewers: all-roles-large4, all-roles-flash,
all-roles-glm, all-roles-deepseek, ux-reviewer.

## Headline

The round-2 batch is real and most claims verify, but it was NOT safe to sign as shipped: the
R2-1 tx-demand gate re-blinds the health check to a dead endpoint (the primary failure mode
this control exists for), the fail-back verify baseline was sampled from the wrong config's
counters, and the v4 mirror of the IPv6 blackhole was missing (plaintext bypass in one config
shape). All CRITICAL/HIGH findings are fixed in fd426b0 (iOS) / 8a87c65 (Android); builds re-run
green on the mini after the batch (compile/link only — still zero runtime testing).

## (a) Per-fix verification (convergent verdicts)

| Item | Verdict | Notes |
|---|---|---|
| R2-1 tx-demand gating | **PARTIAL → REGRESSED (R3-C1)** | mechanism present; gate unsound for dead endpoints (see below) |
| R2-1 idle-defer | **BROKEN (R3-H1)** | baseline cross-config; defer left model/engine divergent |
| R2-2 v6 blackhole | FIXED (5/5) | v4 mirror was missing → R3-H2 |
| R2-3 parser hardening + fail-closed | FIXED (5/5) | "Go-parsed preference" wording inverted in the record — Swift parse preferred, Go fallback (code comment says so; functionally fine) |
| R2-4 Android no charge failed fail-back | FIXED (5/5) | both call sites verified |
| R2-5 verify-cancel model reality | FIXED (5/5) | gen + revert-fail + fault paths all rewind |
| R2-6 fault/verify + 2-fault | FIXED (5/5) | |
| R2-7 Keychain migration | **PARTIAL (R3-H5, R3-M ext)** | exists but destroys config on save failure (5/5); extension-side migration + "enabled but no fallbacks" event NOT implemented |
| R2-8 candidate failure counter | **PARTIAL (R3-H4)** | works on-primary; on-fallback branch recomputes `idx+1`, skip never read (deepseek/flash/ux; glm+large4 rated FIXED — disagreement noted) |
| R2-11 Android single-timestamp `<=` gate | FIXED (5/5) | |
| R2-12 eligibility defer | FIXED (5/5) | |
| R2-13 ConfigStore upsert+lock+dup-ok | FIXED (5/5) | |
| R2-14 cache-based change detection | FIXED mechanism; **regression R3-M1**: cache written before IpcSet abort (flash F-9, main-agent verified) |
| R2-15 (host-only, serverAddress, StopTunnel on settings fail, applyTs after apply, shared DNS budget) | FIXED (5/5) | "skip unresolvable peers" NOT implemented — all-or-nothing retained; reviewers agree keeping it is the safer choice (skipping a peer under replace_peers would blackhole its AllowedIPs) |
| R2-10 (listed deferred) | **shipped fail-closed on iOS** (`guard !dnsServers.isEmpty`) — record correction; needs a distinct error message (R3-M6) |
| C-2 health signal | PARTIAL: threshold/grace/sustained/absolute-ts all good; R3-C1 residual | |
| H-2/H-3 NE settings | FIXED with residuals: R3-H2 (v4 bypass), R3-H3 (settings never re-applied on switch), no-peer config starts "connected" (R3-M4) | |

## (b) New findings (deduped across 5 models; main-agent verified where marked *)

| # | Sev | Perspective | Finding | Fix |
|---|---|---|---|---|
| R3-C1 | CRITICAL | logic/red-team (ux N1; root corroborated by 3 others) | `staleNow = anyPeerStale && !rxFresh && txActive`: WG cannot advance tx without a session, so a dead endpoint (post REJECT_AFTER_TIME ~180s) or never-handshook peer reads "idle" forever → no fail-over on the most common failure. Pre-R2-1 code detected this. | `staleNow = anyPeerStale && !rxFresh && (txActive \|\| primaryKeepaliveSec > 0)` — with PersistentKeepalive>0 a healthy tunnel handshakes every keepalive interval, so handshake age alone proves death. Family configs should set `PersistentKeepalive = 25`. *fixed fd426b0* |
| R3-H1 | HIGH | logic (deepseek N-1, flash F-1/F-2, glm F1/F1b, ux N2) | Fail-back verify baseline `txAtFailbackApply = txTotal` captured pre-apply from the outgoing fallback's counters; replace_peers resets post-apply counters → idle check compares across configs → healthy primary falsely reverted, 2 attempts → disarm with false "primary still down"; defer also left `activeFallbackIndex` set while engine runs primary → on-fallback branch skips the known-good fallback (`next = idx+1`) → HOLD on dead primary | sentinel `-1`, settle baseline on first post-apply tick; on defer model reality (activeFallbackIndex=nil, nextFallbackIdx=idx, stay on primary) and count deferral against the 2-attempt episode cap (bounds the 30-min re-apply loop). *fixed fd426b0* |
| R3-H2 | HIGH | security-critic (5/5: F3-1/N-6/N3/F-3) | v6-only-address config → `ipv4Settings` never installed, `ipv4Settings?.includedRoutes` no-ops → IPv4 bypasses tunnel in plaintext while UI shows Connected | always install ipv4Settings; no v4 address → TEST-NET dummy 192.0.2.1/32 + computed v4Routes (or 0.0.0.0/0 blackhole). *fixed fd426b0* |
| R3-H3 | HIGH | security-critic/logic (deepseek N-2, flash F-5, glm F3) | NE settings (addressing/routes/DNS) installed once from primary, never re-derived on switch → after fail-over, DNS/routes still primary's; split-tunnel DNS servers not routed into tunnel leak plaintext | fail-closed shape validation at start: every fallback must share primary's address/DNS/AllowedIPs or fail-over disables with a visible event. *fixed fd426b0* |
| R3-H4 | HIGH | logic (deepseek N-5, flash F-4, ux) | on-fallback branch `let next = idx + 1` ignores `nextFallbackIdx` → a twice-failed candidate retried every tick forever, blocks later candidates | `let next = max(nextFallbackIdx, idx + 1)`. *fixed fd426b0* |
| R3-H5 | HIGH | data-exposure/logic (5/5: N-3/F4/F-6/F3-2/N5) | Keychain migration: `ConfigStore.save(legacy,…)` result ignored, then `removeObject` deletes the legacy copy → keychain failure = permanent config (private key) loss | delete legacy only when save returns true (both keys, both platforms). *fixed fd426b0* |
| R3-A1 | HIGH | logic (ux N7, main-agent verified*) | Android backoff deadlock: after reboot following a recorded failover, persisted `lastFailoverElapsedMs` (previous boot, large) makes `now - anchor` negative `< minInterval` → backoff never ok → fail-over dead until uptime exceeds old anchor | negative delta = "anchor from before this boot" → pass. *fixed 8a87c65* |
| R3-A2 | MEDIUM→fixed | logic (glm F6, flash F-17) | forward last-resort revert-to-origin charged budget + "switched A→A" notify, and armed fail-back to the already-active origin | `isRevert = currentId == fromId` (drop isFailback condition); revert-to-origin arms no failback. *fixed 8a87c65* |
| R3-M1 | MEDIUM | logic (flash F-9, verified*) | DDNS cache updated inside resolveEndpoints even when a sibling peer's failure aborts before IpcSet → engine runs old IP but cache says new → update never applied until another change | stage resolutions, `commitResolved` only after successful start/apply/refresh. *fixed fd426b0* |

### MEDIUM/LOW trailing into the runtime-test cycle (not fixed this batch, by design)
Android `failback` RMW outside `exclusively` can lose an attempts increment (glm F7/flash F-13/large4 F3-3/deepseek N-14, 4/5); Android failed forward attempts charged vs iOS free — platform asymmetry to decide (ux N9); Android user-path error text in notifications/logcat (deepseek N-16, ux N10, large4 F3-7); Go error text crossing to NSError/UI (deepseek N-11, glm F5, flash F-11); Room auto-migration edges 23→24/25→26/28→29/44→45/48→49 unverified (glm F8 — check before shipping); PENDING_TTL orphans in-flight start (ux N8); fail-back launch gated on shared budget can strand on fallback up to 6h (flash F-10); DNS-less configs hard-fail with opaque error code 4 (ux N6/deepseek N-7 — record says deferred, code ships fail-closed; make the error specific); engine-fault counter never reset after recovery → 60s re-apply churn (glm F9); JSON-decode-failure bypasses handleEngineFault (ux N11/glm F10); rx-trickle defeats staleness (deepseek N-9); handshake-but-no-data reads healthy (glm F17); candidateFailures never decay (deepseek N-18); failbackDisarmed not cleared on fallback→fallback (deepseek N-22); config edit while connected leaves stale primaryConfig (deepseek N-10); fd ownership/finalizer (deepseek N-20, flash F-8, large4 F3-4 — os.File double-close is guarded, finalizer-after-reuse is the hazard); legacy inline providerConfiguration keys still honored (deepseek N-21/large4 F3-9); 1 Hz episodeActive poller (flash F-14); UI never surfaces HOLD/disarmed (ux N13/deepseek N-23); Keychain save failure silent in UI (ux N15); parser BOM/space-split Address edges (glm F12); hostOnly keeps port for dotless hostnames (flash F-12 — unreachable in practice, dismissed by deepseek).

### Dismissed with rationale (main-agent spot checks)
- macOS extension entitlements: `macos/PacketTunnelMac/PacketTunnelMac.entitlements` EXISTS with app-group + NE + keychain-access-groups (glm F15/large4 F3-8 were packet-omission artifacts, not repo facts). Note: the NE entitlement also sits in the macOS APP target's entitlements — harmless but should be removed at signing time.
- R2-15f "skip unresolvable peers": not implemented; keeping all-or-nothing is the safer behavior (4/5 agree).
- large4 F5 cross-device app-group sync: still factually wrong (per-device containers); reaffirmed dismissal.
- CTLIOCGINFO/sockaddr_ctl, StatusJSON slice pointers, Go mutex confinement, Swift queue confinement, event-string redaction: re-verified clean by multiple models.

## (c) Model × perspective matrix + verdict (Step 4, matrix-verdict skill)

Agreement per perspective (round 3, 5 models): logic-auditor ~80% (4-5/5 on all state-machine
findings; R2-8 verdict split 3 PARTIAL / 2 FIXED); security-critic ~85% (v4 bypass 5/5, NE-on-switch
3/5); data-exposure ~80% (migration data-loss 5/5, error-text 3/5); red-team — no unique valid
criticals; ux — 1 unique-severity CRITICAL (N1) whose root mechanism (tx-counter semantics) was
independently surfaced as HIGH by 3 other models. Unique valid findings per model: ux: N1, N7
(verified real); glm: F8 (Room migration edges — unverified, check before ship); flash: F-9
(verified real); deepseek/large4: mostly convergent. No CRITICAL was wholly missed by all but one
model — the unique-severity item's root cause had 3+ independent detections.
**Verdict: EFFICIENT** (4 all-roles + ux) sufficed for this project type; the 16-spawn RIGOROUS
variant is not justified — agreement is high and no model-unique CRITICAL hid from the others.
Keep for future rigorous runs: all-roles-large4, all-roles-deepseek, ux-reviewer.

## (d) Step 5 — agent archive

All 5 round-3 subagents (r3-large4/flash/glm/deepseek/ux) confirmed idle after their single turn
(`agents.list`: all `status: idle`, `pending_turn: false`). In-session subagents cannot be
archived individually; they archive with this session. No headless workers were spawned.

## (e) Fix batch + state

- tunbridge-ios **fd426b0** (+ visibility build fix **aeb7e2e**): R3-C1, R3-H1, R3-H2, R3-H3, R3-H4, R3-H5, R3-M1 (+ no-peer guard, MTU=0 guard).
- wgtunnel-android (feat/tunnel-failover) **8a87c65**: R3-A1, R3-A2.
- All 3 targets rebuilt green on the mini after the batch (iOS sim + macOS `BUILD SUCCEEDED`,
  Android `assembleStandaloneDebug` + `testStandaloneDebugUnitTest` `BUILD SUCCESSFUL`, 2026-12-22) — compile/link only, still zero runtime testing.

## (f) Runtime test plan for the first on-device test (task 3 gate)

1. macOS app, v4-only config: verify ipv4+ipv6 routes and DNS are ACTUALLY installed on the
   utun and traffic enters it (round-1 PT-2 class); DNS resolves through the tunnel.
2. Settle tx_bytes semantics live: dead endpoint + active user — does tx advance? (drives R3-C1;
   configs should carry PersistentKeepalive = 25 regardless).
3. Keychain access group resolves identically in app and extension processes (real provisioning).
4. Fail-over to a hostname-endpoint fallback: apply resolves, DNS still works post-switch
   (R3-H3 validation must not have disabled fail-over).
5. Idle fail-back: defer path keeps primary + rewinds cursor (no false revert, no disarm loop).
6. Android: reboot-after-failover backoff (R3-A1), revert-to-origin uncharged (R3-A2).

## (g) Deferred (unchanged, need Ben's go-ahead — R2-16 + round-3 mediums/lows)

Shared app-group suite on Apple-Silicon side-by-side; AfterFirstUnlock vs pre-unlock always-on;
private/CGNAT DDNS answers (accepted by design); Android failback Room persistence;
ticker-while-armed; R2-9 cursor wrap; plus all MEDIUM/LOW items in (b) trailing into the
runtime-test cycle.
