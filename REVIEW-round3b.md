# TunBridge security review — Round 3b supplemental synthesis (2026-12-22)

5 reviewers (all-roles-large4/flash/glm/deepseek + ux-reviewer) reviewed ONLY the files rounds 1-3
had not covered: Android UI screens (MonitoringScreen, TunnelSettingsScreen), SettingsViewModel,
DI modules, AppSettings, strings.xml, app/build.gradle.kts, and both project.pbxproj files
(~171 KB inline each). This closes the full-surface-coverage gap; REVIEW-PROCESS.md now makes
full-source coverage the standing default for every future round. Main agent re-verified the
top items against the repo; S-C1 web-verified against Apple TN3134.

## Convergent findings and dispositions

| # | Sev | Models | Finding | Disposition |
|---|---|---|---|---|
| S-1 / S3B-1 | HIGH (CRITICAL-class) | 5/5 | `fallbackToDestructiveMigration(true)` + only 5 of ~26 schema edges registered → routine upgrade from a gap version silently wipes ALL tables incl. private keys | **FIXED**: fallback removed (fail closed on missing path — loud crash instead of silent wipe); v51 + AutoMigration(50,51) added. Trailing: audit which schema versions ever shipped (gap edges 24→25, 26→28, 29→44, 45→48 now fail loudly — acceptable fail-closed; add MigrationTestHelper coverage before release) |
| S-2 / S3B-12 / S-8 | HIGH/MED | 4/5 | fail-over threshold UI offered 60/120 s — below WG RekeyAfterTime+margin → phantom fail-overs (round-1 C-2 class) re-opened via settings; no clamp below UI | **FIXED**: dropdown floored at 180; domain clamp `coerceIn(180, 3600)` at the persistence chokepoint |
| S-C1 | HIGH | glm (web-verified TN3134) | macOS PacketTunnelMac is an **app extension**; for Developer ID distribution on macOS 11+ a packet-tunnel provider must be a **system extension** (MAS-only exception). First macOS runtime test would fail at extension load | **OPEN — Ben decision**: distribution channel (Mac App Store keeps appex; Developer ID/direct needs sysex conversion: productType, sysex entitlements, OSSystemExtensionRequest activation). Mechanical pbxproj prep below is done either way; conversion queued for the ADP step |
| S-H2 / S3B-8 | HIGH | 4/5 | embedded TunBridgeCore.xcframework lacked `CodeSignOnCopy` → archive/notarization failure once team attached | **FIXED** both pbxproj (plus: removed an illegal `//` comment that briefly broke project parsing — pbxproj is old-style plist) |
| S-H3 / S3B-9 | HIGH | 3/5 | no `ENABLE_HARDENED_RUNTIME` on macOS targets → notarization rejection | **FIXED** all 4 macOS target configs |
| S-13 | LOW | 2/5 | iOS PacketTunnel target missing `SKIP_INSTALL = YES` | **FIXED** |
| — | LOW | round-3 note | NE entitlement in macOS APP target entitlements | **FIXED** removed (stays on extension targets) |
| S-9 / S3B-18 / S-M4 | LOW | 3/5 | strings.xml corrupted line (upstream artifact since d1e9e44): stray `ter network changes before` after `wildcard_bssid_desc` | **FIXED** (stray fragment removed; original element unrecoverable from history — flagged to upstream pattern) |
| S-7 / S3B-26 | LOW | 2/5 | `keepDebugSymbols` at buildTypes scope → release APKs ship native symbols | **FIXED** moved into debug block |
| S-2(keystore) / S3B-17 | MED | 2/5 | release signing falls back to in-repo keystore path | **Verified clean**: `local.properties`, `*.keystore`, `/app/keystore/` all gitignored — recorded, no change |

## Ben's 2026-12-22 feature asks — IMPLEMENTED (commits 39df234 iOS / 0417525+c46d4f1 Android)

1. **App-wide DDNS toggle**: Android `monitoring_settings.ddns_recovery_enabled` (default ON) —
   effective per tunnel = global OR per-tunnel `is_ddns_tunnel` (one switch covers all tunnels,
   per-tunnel switches remain as opt-ins); UI toggle in Monitoring → Recovery. iOS/macOS:
   `ddnsRecoveryEnabled` in app-group defaults (default ON), toggle in the new settings section;
   the extension's RefreshEndpoint calls are gated on it.
2. **All automation ON by default**: fail-over enabled default true (iOS `loadFailoverEnabled`,
   Android `failover_settings.enabled`), DDNS default true, seamless recovery already true.
3. **User-settable variables in the UI**: iOS/macOS settings section with steppers (max
   fail-overs per window, budget window hours, fail-back delay minutes, max fail-back attempts,
   unhealthy-after seconds) persisted to app-group defaults, read fresh by the extension each
   tick (generation bump applies changes to a running tunnel). Android: 7 dropdowns in
   Monitoring → Fail-over (threshold [floored 180], max/window, min interval, cooldown,
   recovery attempts, fail-back delay, max fail-back attempts) via Room `failover_settings`
   (new `failback_hold_down_sec` + `max_failback_attempts` columns, DB v51); coordinator now uses
   the settings values for hold-down and the fail-back attempt cap.

## Trailing items (documented, not fixed — need go-ahead / runtime verification)

- S3B-2: root-executed PreUp/PostUp script toggle persists consent once (upstream feature) — recommend per-config script confirmation; Ben decision.
- S3B-5/6/13/14 data exposure: endpoints/peer info in notifications, optional-plaintext DB backups to Downloads, remote-control bearer key handling, plaintext Room key store (Android H-13 analog) — deferred with R2-16 class.
- S3B-3/S-4: verify kill-switch gate on the Android FORWARD fail-over path at runtime (launchFailback gate was verified round 1; UI toggle currently ungated despite its summary string).
- S-2/S-3 flow.first{} wedge in SettingsViewModel intents (MEDIUM) — add withTimeoutOrNull.
- S3B-24: app icons / PrivacyInfo.xcprivacy / MARKETING_VERSION / extension Info.plist NSExtensionPointIdentifier — submission checklist for the ADP step. DEVELOPMENT_TEAM wiring awaits team name.
- S3B-10 x86_64 ABI split mismatch, S3B-11/S-11 UI nits, S3B-20 Koin positional wiring, S3B-22/23/25 state nits — recorded.

## Build state after this batch

All 3 targets green on the mini 2026-12-22: iOS sim + macOS `BUILD SUCCEEDED`; Android
`assembleStandaloneDebug` + `compileStandaloneDebugKotlin` + `testStandaloneDebugUnitTest`
`BUILD SUCCESSFUL` (incl. Room MigrationTest at v51). Compile/link only — zero runtime testing.

## Step 5

All 5 r3b-* agents confirmed idle after their single turn; in-session agents archive with the session.

## Addendum (2026-12-22, Ben's decisions)

- **Per-tunnel DDNS is now OPT-OUT** (Android commit 2ca73cc): effective =
  `appWideDDNSRecovery && !tunnel.isDDNSTunnel`; the per-tunnel switch is relabeled
  "Exclude from DDNS recovery". iOS/macOS have a single primary+fallback, so the
  app-wide toggle there is the only switch.
- **macOS provider is now a SYSTEM extension** (iOS commits 9f716c2/ef19562/d9b7149/6a2bc0b/ef667b8),
  per Ben's decision + TN3134 (Developer ID requires sysex; appex is MAS-only):
  productType `com.apple.product-type.system-extension`, wrapper `systemextension`,
  embed in SystemExtensions (dstSubfolderSpec 16) with CodeSignOnCopy, forced `-bundle`
  link (productType sysex links as executable; NE providers are bundles), sysex Info.plist
  (`com.apple.system-extension` point + NetworkExtension/NEProviderClasses/NEMachServiceName),
  extension entitlement `packet-tunnel-provider-systemextension`, app entitlement
  `com.apple.developer.system-extension.install`, and `OSSystemExtensionRequest` activation
  in `TunnelManager.start` before the VPN starts (user approves once in System Settings).
  Compile-verified green on the mini; **runtime behavior unverified until ADP + device test** —
  first runtime test must confirm the sysex activates and the provider loads.
- Builds after these changes: iOS sim + macOS `BUILD SUCCEEDED`; Android
  `assembleStandaloneDebug` + unit tests `BUILD SUCCESSFUL` (all on mini, 2026-12-22).
