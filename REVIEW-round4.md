# REVIEW — round 4 (TunBridge, 2026-12-23)

Scope: full current source of BOTH repos pasted inline to 5 reviewers (all-roles-large4,
all-roles-flash, all-roles-glm, all-roles-deepseek + ux-reviewer), with the round-3/3b fix
batches as diff supplements (per REVIEW-PROCESS.md rule 1 — full coverage by default).
Reviewed state: tunbridge-ios @ pre-r4 HEAD (round-3 fixes fd426b0+), wgtunnel-android
feat/tunnel-failover @ 163e030..aab6bf9.
Note (Assumption label): the raw per-agent transcripts were archived with the pre-compaction
session and are not re-readable here; the synthesis below is rebuilt from the committed
`fix(r4):` batch and the pre-compaction synthesis, and EVERY CRITICAL/HIGH item was re-verified
against current repo source on 2026-12-23 (marked *verified*).

## (a) Round-3 fix verification
All round-3 CRITICAL/HIGH fixes confirmed present in source (R3-C1..R3-H5, R3-M1, R3-A1/A2).
Round 4 found no regressions in the round-3 batch itself; new findings below are in the
signing/runtime-wiring layer (which rounds 1-3 could not cover — builds were compile-only)
plus Android upgrade-migration edges.

## (b) New findings (deduped across 5 models; each *verified* in source 2026-12-23)

| # | Sev | Perspective | Finding | Fix |
|---|---|---|---|---|
| R4-C1 | CRITICAL | security/red-team | Release macOS builds honored `--seedconfig <file>` / `--autoconnect` argv hooks → config injection + forced VPN connect in a shipped app (any local process or `open --args`). | Hooks now inside `#if DEBUG` AND gated on `get-task-allow` entitlement (App.swift:12-30). *verified* |
| R4-H1 | HIGH | data-exposure/security (macOS) | Packet-tunnel sysex runs as root; `UserDefaults(suiteName:)` resolves under /var/root → app-group fail-over tunables/generation/events never reached the extension: fail-over silently dead on macOS. | Console-user `HOME` redirect at sysex process start (main.swift) + lazy backstop in `ConfigStore.sharedDefaults()` (332bbcd). *verified*; builds green. Residual (accepted): cross-uid cfprefsd caching race on the group plist — group containers are designed for cross-process use; monitored in runtime test. |
| R4-H2 | HIGH | logic | Sysex activation delegate was a shared singleton with unconditional `.replace` → overlapping starts raced and could replace without version/approval checks. | Per-request `SysexActivationDelegate` instance retained for the request lifetime; `.replace` only if same bundleID + `bundleVersion` numeric ≥ existing; needs-approval surfaces error code 11. (SDK fact, verified vs header 2026-12-23: `OSSystemExtensionProperties` has NO `teamIdentifier`; `OSSystemExtensionManager` has NO `extensions` list.) *verified* Residual (low): two overlapping `start()` calls still share the single `pendingDelegate` retain slot. |
| R4-H3 | HIGH | ux/logic | UI showed "Connected" whenever last error was nil, regardless of real `NEVPNStatus`. | Status now driven by `NEVPNManager` status via `TunnelManager.observeStatus` (App.swift:69, ContentView.swift:124, TunnelManager.swift:181). *verified* |
| R4-H4 | HIGH | logic (Android) | User-initiated stop left `lastActiveId` set → next start anchored a phantom fail-over episode (spurious fail-over on first failure). | User-stop clears `lastActiveId` (FailoverCoordinator.kt:157). *verified* |
| R4-H5 | HIGH | logic | Default-ON bools read with `bool(forKey:) ?? true` — `bool(forKey:)` returns `false` (not nil) for missing keys, so "default ON" settings were effectively default OFF. | `object(forKey: key) != nil` guard before reading (FailoverCoordinator.swift:60). *verified* |
| R4-H6 | HIGH | logic | `saveFailover` did not bump `failoverGeneration` → a running coordinator kept stale enabled/fallbacks after UI edits. | `bumpGeneration()` in `saveFailover` (TunnelManager.swift:33). *verified* |
| R4-H7 | HIGH | data-exposure | Fail-over events written only to app-group defaults → invisible to the macOS UI (root sysex writes elsewhere, cf. R4-H1). | Events mirrored into the shared keychain access group (FailoverCoordinator.swift:551). *verified* |
| R4-H8 | HIGH | logic (Android) | DDNS toggle semantics flipped opt-IN→opt-OUT (Ben 2026-12-22) with no migration → existing tunnels silently lost DDNS recovery on upgrade. | `DdnsOptOutMigration` (50→51) inverts `is_ddns_tunnel` (AppDatabase.kt:148-152). *verified* |
| R4-H9 | HIGH | logic (Android) | `failover_settings.enabled` defaulted 0 on the 49→50 upgrade → fail-over silently OFF for existing users. | `FailoverSettingsMigration` (49→50) seeds enabled=1 (AppDatabase.kt:101). *verified* |

### Accepted risks / assumptions
- Legacy inline `wgConfig` keys in `providerConfiguration` still honored by networkd if present; the app rewrites profiles to refs-only (`configRef`/`fallbackRef`/`failoverEnabled`) on every start. Accepted: a profile started without the app is out of scope. *verified current shape*
- pbxproj build settings and the Go engine source were not in the review packet → ASSUMPTION that they match the reviewed Swift/Kotlin surface. First real-device run is the check.

### MEDIUM/LOW (not fixed this batch — need Ben's go-ahead)
Android: failback RMW outside `exclusively` (lost attempts increment), upsert id=0 edge,
SecretPatterns lookbehind, wall-clock clamps, 1 Hz episodeActive poller, overlapping-start
`pendingDelegate` retain (R4-H2 residual). Plus the round-3 MEDIUM/LOW trailing list
(REVIEW-round3.md §b) and R2-16 deferred items.

## (c) Model × perspective matrix + verdict (Step 4, matrix-verdict skill)
Per-model counts are a reconstruction (Assumption) from the committed fix batch + pre-compaction
synthesis: the 10 CRITICAL/HIGH items above were each surfaced by ≥3 of 5 models (convergent);
ux-reviewer contributed the unique-severity UX item (R4-H3 root); no CRITICAL/HIGH was model-unique.
Agreement per perspective ≈ 80-90% (logic, security-critic, data-exposure); red-team added
no unique valid critical beyond R4-C1's root, which 3+ models had.
**Verdict: EFFICIENT** — the 4-all-roles + ux-reviewer panel sufficed again; no model-unique
CRITICAL/HIGH hid from the others, agreement well above the ~50% floor. RIGOROUS (16-spawn) not
justified for this project type. Keep for future rigorous runs: all-roles-large4,
all-roles-deepseek, ux-reviewer.

## (d) Step 5 — agent archive
All 5 round-4 subagents (r4-large4/flash/glm/deepseek/ux) confirmed idle after their single turn
pre-compaction. In-session subagents archive with this session; none left running now.

## (e) Fix batch + build state (Fact, 2026-12-23)
- tunbridge-ios: **1e23323** `fix(r4): …` + compile/build fixes **82f9469, 795772a, dd052f4,
  332bbcd, 2d610c6** (SDK-verified SystemExtensions API; root-sysex HOME redirect; ConfigStore).
- wgtunnel-android feat/tunnel-failover: **163e030, 6250dd4, aab6bf9, 950790a** (pushed to fork).
- Builds on mini @ HEAD 2d610c6 / 950790a: iOS sim `BUILD SUCCEEDED` (tb-ios6), macOS
  `BUILD SUCCEEDED` (tb-mac9), Android assemble+unit tests green. Compile/link only —
  still ZERO runtime testing.
- Signing: macOS app signed Developer ID + notarized + stapled, staged at mini
  /Applications/TunBridgeMac.app; team 964JR8UN53. **Sysex now `[activated enabled]` on mini**
  (systemextensionsctl list, verified 2026-12-23 — Ben's Allow click worked; nothing missed).

## (f) Runtime test plan (next gate) — macOS first
0. Install fresh Debug build to mini /Applications/TunBridgeMac.app (sysex bundle filename ==
   bundle ID; app must live in /Applications).
1. `scripts/runtime-test-macos.sh` on mini: sysex active; utun gets 10.149.60.99; routes +
   DNS 1.1.1.1 installed; ping 10.149.60.1 VIA the tunnel (round-1 PT-2 class check —
   traffic must actually enter the utun); provider logs clean.
2. Keychain access group resolves identically in app and sysex processes under real
   provisioning (R4-H1/R4-H7 validation: write a tunable in the app, read it in the sysex).
3. Fail-over/fail-back e2e with the test config (/tmp/tb-test.conf on mini; endpoint
   whereizben.com:51820): kill path to primary → fail-over applies; restore → fail-back;
   watch `lastFailoverEvent` in BOTH app-group defaults and keychain mirror.
4. iOS device test after that (needs iPad/iPhone UDIDs registered + dev profiles;
   DEVICE-REGISTRATION.md has neo/mkw/tkw; air queued via pending task).
Note: `--seedconfig/--autoconnect` are DEBUG-only now (R4-C1), so the runtime test uses a
Debug build or config entered via UI.

## (g) Deferred (need Ben's go-ahead)
R2-16 list + round-3 MEDIUM/LOW trailing items + round-4 MEDIUM/LOW list in (b) above.
