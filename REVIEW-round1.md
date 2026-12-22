# TunBridge security review — Round 1 synthesis (2026-12-22)

Rigorous review per security-review skill: 5 agents (all-roles-large4/flash/glm/deepseek + ux-reviewer),
each reviewing all perspectives. Subagent file access was denied by session policy, so all agents
reviewed from inline-pasted source (71KB). All findings below were verified by the reporting agent
against the code; main agent independently re-verified the top items.

## Headline

The iOS/macOS app is NOT runtime-safe as built. Compile-only verification gave false confidence:
the tunnel start fails open, no routes/IPv6/DNS are installed, interface addressing is hardcoded,
and the health check (30s handshake-age threshold) contradicts WireGuard's 120s rekey cadence —
so fail-over fires on healthy tunnels and exhausts its own budget within minutes. Do not proceed
to on-device testing until the CRITICAL/HIGH fixes land.

## Model agreement on the top findings (5/5 unless noted)

| # | Finding | Severity | Models |
|---|---------|----------|--------|
| C-1 | Fail-open tunnel start: guard failure -> completionHandler(nil) = "success"; no engine, no settings, UI shows connected, traffic in clear (PacketTunnelProvider.swift:51-56) | CRITICAL | 4/4 (large4 F3, flash F-01, glm H3, ux F-01); deepseek PT-1 — effectively 5/5; main-agent verified |
| C-2 | 30s stale threshold vs WireGuard RekeyAfterTime=120s (verified in engine source): healthy/idle tunnels read stale -> phantom fail-overs burn the 3-per-6h budget in minutes -> real outages HOLD "budget exhausted" (FailoverCoordinator.swift:39,99-100) | CRITICAL | 4/4 (glm C1, ux F-02, flash F-02, large4 F1); main-agent verified constant |
| H-1 | Fail-back verification structurally cannot succeed: single sample at t>=45s requiring age<=30s means handshake must land in [15s,45s]; normal handshake at t+2s reads 43s -> revert; idle device never handshakes -> always revert; each attempt spends budget (:113-125) | HIGH | 4/4 (deepseek SW-1, ux F-03, flash F-04, large4 F1 chain) |
| H-2 | NE settings install no includedRoutes, no ipv6Settings, no dnsSettings (:64-66) — IPv6/DNS bypass tunnel; possibly no traffic captured at all (runtime-verify) | HIGH | 4/4 (deepseek PT-2, glm H1, flash F-06, large4 F4) |
| H-3 | Interface addressing hardcoded 10.0.0.1/10.0.0.2/24; config [Interface] Address never parsed — cryptokey-routing mismatch blackholes standard configs (:64-65) | HIGH | 4/4 + main-agent verified |
| H-4 | failoverIndex never reset on fail-back success and advanced before ok-check — after one cycle with 1 fallback (macOS), fail-over permanently dead for the session (:68,116-119,150-154) | HIGH | 3/3 (ux F-04, flash F-03/F-12, large4 F2) |
| H-5 | Fail-back shares the 3-per-6h budget with forward fail-over; retries every 30min indefinitely -> budget starvation disables the safety control | HIGH | 4/4 (deepseek, flash F-05/F-07, ux F-10, large4 F6) |
| H-6 | Android: failed fail-back charges budget TWICE (attempt record + revert finalize record) | HIGH | 3/3 (deepseek AND-1, ux F-10, flash F-07, large4 F6) |
| H-7 | Android: launchFailback doesn't check origin cooldown -> last-resort restarts the HEALTHY fallback (stop->start bounce every 30min) | HIGH | 3/3 (deepseek AND-2, glm M6, large4 F6) |
| H-8 | DNS resolution under global mutex with NO timeout (context.Background) — wedges StatusJSON AND MobileStopTunnel; user cannot disconnect (mobile.go:71-76) | HIGH | 3/3 (deepseek GO-4, glm M1, ux F-07, large4 F7) |
| H-9 | Data race: start()/stop() mutate coordinator state from NE callback queues while tick() runs on the private queue — crash/switch-after-stop risk | HIGH | 3/3 (deepseek SW-4, glm M2, flash F-09) |
| H-10 | Generation mismatch permanently disables fail-over (no re-arm); bumped unconditionally in TunnelManager.start/stop — double-tap Connect silently kills the safety control | HIGH | 2-3 (ux F-05, glm H5) |
| H-11 | Engine death invisible: running=false / IpcGet-fail->empty peers -> Swift guard silently returns every tick forever; blackhole, no event, no recovery | HIGH | 4/4 (deepseek SW-9/GO-5, glm M3, ux F-06, flash F-14) |
| H-12 | State divergence after failed fail-back revert: engine on primary, coordinator believes fallback; forward path skips known-good fallback -> permanent HOLD on dead config | HIGH | 2/2 (glm H4, ux F-09) |
| H-13 | Plaintext private keys in app-group UserDefaults + providerConfiguration (networkd store on macOS); raw Go error text (hostnames) persisted to lastFailoverEvent/NSLog | HIGH | 4/4 (deepseek SW-5/MAC-1, glm M5, flash F-13, large4 F10/F11, ux F-16) |
| H-14 | Android: launchFailback bypasses FailoverPolicy.eligibleCandidates (no failoverEligible/network-scope checks) — may activate a tunnel where policy forbids | HIGH | 1 (flash F-11) — needs verification against FailoverPolicy source |
| H-15 | DDNS trust: system resolver, addrs[0] only, unfiltered answers; on-path attacker can pin endpoint (DoS/traffic analysis); lookups leak hostname to LAN; resolve-during-tunnel may hairpin into utun | HIGH | 3-4 (deepseek GO-1/GO-2, glm M4/L1, flash F-10, large4 F8) |

## MEDIUM (deduped, selected)
- Wall-clock timing everywhere (NTP step -> false stale / frozen timers / budget bypass) — 3 models
- Android failback cleared on network change (defeats return path); also cleared by initial emission — deepseek
- Android failback memory-only (@Volatile, no Room) — process death strands family on fallback — glm, flash
- Ticker runs indefinitely while failback armed ("zero polling while healthy" broken) — 3 models
- Android failback mutated outside exclusively (4 places); network-change gate not re-valided under lock — ux, flash, large4
- fd ownership: Go wraps extension-owned utun fd; error paths may close it; no dup — ux, flash
- max() aggregation masks never-handshook peer in multi-peer configs (-1 ranks healthiest) — ux, flash
- nil app-group suite (provisioning mistake) -> all defaults?. no-op silently -> budget never persists + generation cancel never fires (fails OPEN) — deepseek SW-10
- macOS managers?.first picks arbitrary VPN manager — deepseek, large4 F9
- bumpGeneration unsynchronized cross-process RMW + cfprefsd caching — deepseek
- StartTunnel aborts if ANY hostname fails to resolve (all-or-nothing) — deepseek
- iOS+macOS share one app-group suite: on Apple-Silicon Macs both apps can run side-by-side -> state crosstalk — flash F-16 (large4 F5 claimed cross-DEVICE sync — INCORRECT, app-group containers are per-device; dismissed with rationale)
- large4 F12: RefreshEndpoint changed-detection compares resolved IP vs raw hostname -> always "changed" for hostname endpoints -> IpcSet every refresh (inefficiency, not correctness) — verified by main agent

## LOW / UX (selected)
- Revert notifications read as ordinary "switched from B to B"; recurring HOLD notifications — ux, flash
- stop() doesn't clear enabled/state (Swift) — deepseek
- HOLD "cancelled: user action" written forever -> permanent synthetic fault in UI — deepseek
- fd scan: first match, no ownership proof, 0...1024 bound — deepseek, ux
- No kill switch on iOS/macOS (accepted risk, restated): extension death -> plaintext; document prominently — large4 F16
- Fail-back revert apply not budgeted (inconsistent with shared-budget claim) — large4 F17
- UX overall: no UI surfacing of fail-over-disabled/HOLD states

## Dismissed / corrected
- large4 F5 cross-device app-group sync claim: INCORRECT (containers are per-device); the real issue is Apple-Silicon side-by-side (flash F-16). Dismissed with rationale.
- deepseek/glm/flash all verified-clean: sockaddr_ctl layout + CTLIOCGINFO constant correct; StatusJSON slice-pointer pattern safe; Android launchFailback retains kill-switch gate + multihop skip; new Android code logs tunnel ids only (F22 lesson holds); ApplyConfig aborts before IpcSet on resolution failure (running config untouched).

## Recommended fix order (proposed)
1. C-1 fail-open start -> real NSError on every guard failure.
2. C-2 health-check redesign: threshold >=180s, never-handshook grace after start/switch, sustained staleness (N ticks), rx/tx progress signal; fail-back verification = handshake timestamp AFTER apply (add absolute lastHandshakeTimeSec to StatusJSON).
3. H-2/H-3 network settings from config: parse [Interface] Address/DNS, includedRoutes from AllowedIPs, ipv6Settings, dnsSettings.
4. H-4 failoverIndex: in-memory cursor from activeFallbackIndex; reset on return to primary; advance only on success.
5. H-5/H-6/H-7 budget: separate fail-back budget or fail-back-free; cap retries per episode (disarm after N); Android: no budget record on revert finalize; cooldown check in launchFailback (bail without bouncing healthy fallback).
6. H-8 DNS timeout (context.WithTimeout 3-5s) + resolve outside mutex where possible.
7. H-9 queue-confine start/stop (queue.sync).
8. H-10 generation re-arm on mismatch; bump only on real state change.
9. H-11 engine-death fault state: event + recovery attempt + UI surfacing.
10. H-12 revert-failure: model reality (activeFallbackIndex=nil) or bounded revert retry.
11. H-13 error-text sanitization now; Keychain storage for keys as follow-up.
12. H-14/H-15 Android eligibility check + DDNS answer validation (reject loopback/link-local, try all addresses, keep last-known-good).
Then round 2 re-review of the fixes.
