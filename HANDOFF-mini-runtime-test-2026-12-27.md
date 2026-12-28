# Handoff — TunBridge macOS runtime test on the mini (2026-12-27 evening)

Start a new Vibe session ON THE MINI (tmux), attach this file. Everything below is
self-contained; secrets are never in this doc (locations only).

## Goal
First runtime test of the TunBridge macOS app on the mini: get the v2 system
extension (sysex) installed and activated, connect the test tunnel, verify traffic
actually enters the utun (round-1 PT-2 class bug), then fail-over/fail-back.

## Repos / builds (all on mini)
- Repo: `~/Dropbox/Ben/github/tunbridge-ios` (= `/Volumes/USB-C Data/Dropbox/...`),
  origin `sethTN-collab/tunbridge-ios`, main @ `13c3138` (Debug = Automatic signing
  team 964JR8UN53; Release = manual Developer ID profiles `94233308-05c3-4a89-9f1e-e1a1d4b9057e`
  (app) / `c5a6b577-27cc-4167-95b0-397eb228ec61` (sysex), installed in
  `~/Library/Developer/Xcode/UserData/Provisioning Profiles/<UUID>.mobileprovision`).
  Sync: `git fetch origin && git reset --hard origin/main` (syncthing dirties trees).
- Build (Debug): `security unlock-keychain -p <pw> ~/Library/Keychains/tunbridge-dev.keychain && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project macos/TunBridgeMac.xcodeproj -scheme TunBridgeMac -destination 'generic/platform=macOS' -configuration Debug -derivedDataPath /tmp/tb-mac31 -allowProvisioningUpdates build`
  (keychain pw = the one used in the 2026-12-27 ss5 session builds; ask Ben if unsure).
  Product: `/Volumes/USB-C Data/Xcode/Build/Debug/TunBridgeMac.app` → restage:
  `pkill -f "Contents/MacOS/TunBridgeMac"; rm -rf /Applications/TunBridgeMacDebug.app && cp -R <product> /Applications/TunBridgeMacDebug.app`
- Android fork: `~/github/wgtunnel-android` branch `feat/tunnel-failover` (push: `git push fork HEAD:feat/tunnel-failover`).

## Current state (verified 2026-12-27 ~21:45 PST on mini)
- v1 sysex `com.sethtn.tunbridge.mac.PacketTunnel (0.1.0/1)` = `[terminated waiting to uninstall on reboot]`
  (removed via System Settings; old cert `31194DD4…` orphaned). May need a mini reboot later if replace complains.
- New DID cert SHA1 `5955E8181E6AF335D699ACAEDD73D2133E110BD8` in `~/Library/Keychains/tunbridge-dev.keychain`
  (cert+key imported; loose key file `~/tunbridge-did.key` — Ben deletes after confirming Keeper copy; pubkey already matches keychain copy, verified).
- Old revoked Apple Development identity (team A287F4C27J) deleted from login keychain.
- Ben revoked the old Development cert (2027/12/23) on the portal → next `-allowProvisioningUpdates` build creates a fresh Apple Development cert+key + "Mac Team Provisioning Profile"s.
- sysextd root cause of error 8 (`OSSystemExtensionErrorCodeSignatureInvalid`, log line
  `-67050 code failed to satisfy specified code requirement`): macOS 27.0.1 rejects UNNOTARIZED
  Developer ID sysex at activation (spctl: "Unnotarized Developer ID" → rejected). Fix for runtime
  test = dev-signed (Automatic) Debug build. Fix for distribution = notarize the DID build later.
- Debug CLI hooks (Debug builds only, gated by file `/tmp/tunbridge-debug-gate` on mini — exists):
  `--seedconfig /tmp/tb-test.conf`, `--autoconnect`, `--deactivate`. Launch headless:
  `cd /Applications/TunBridgeMacDebug.app/Contents/MacOS && nohup ./TunBridgeMac --seedconfig /tmp/tb-test.conf --autoconnect > /tmp/tb-app-stdout.log 2>&1 < /dev/null & disown`
- Logs: `~/Library/Group Containers/group.com.sethtn.tunbridge.mac/app.log` (app) and `provider.log` (sysex).
- Test peer conf: `/tmp/tb-test.conf` on mini (client identity = unused `aaglaptop` peer on ss5,
  addr 10.149.60.24/32, endpoint 10.0.1.159:51820, DNS 1.1.1.1, AllowedIPs 0.0.0.0/0). ss5 wg0 has the peer.

## Next steps (in order)
1. In Xcode GUI on mini: for targets TunBridgeMac AND PacketTunnelMac → Signing & Capabilities (Debug,
   team 964JR8UN53, automatic) → ensure App Groups (`group.com.sethtn.tunbridge.mac` CHECKED),
   Network Extensions (check packet-tunnel/systemextension-relevant boxes), System Extension (usage desc fine).
   Do NOT remove/re-add capability tiles. Then delete stale `Mac Team Provisioning Profile*` files from
   `~/Library/Developer/Xcode/UserData/Provisioning Profiles/`.
2. Rebuild with `-allowProvisioningUpdates` (step above) → expect new dev cert + profiles, BUILD SUCCEEDED. Restage to /Applications/TunBridgeMacDebug.app.
3. Launch headless with --seedconfig/--autoconnect. Expect ONE "Allow" for the sysex:
   System Settings → General → Login Items & Extensions → Network Extensions (or Privacy & Security prompt).
4. Verify on mini: `systemextensionsctl list` shows `(0.1.0/2) [activated enabled]`;
   `scutil --nc list` shows the VPN Connected; a utun has `inet 10.149.60.24`;
   `tail app.log provider.log`; run `/tmp/runtime-test.sh` (ping 10.149.60.1 via tunnel).
5. Report results back to Ben; then fail-over/fail-back test with a second config, then iOS device test
   (needs device UDIDs in DEVICE-REGISTRATION.md — collect from neo/air/mkw/tkw when up).

## Related docs
- `REVIEW-round1..4.md` in repo root (review syntheses + deferred items R2-16).
- Fleet context: `~/fleet/context/Agent-Knowledge.md` (AK entries through 2026-12-27/28).
- Standing rules: `~/fleet/context/AGENTS.md` (verify-before-instruct, secrets never in chat/docs,
  fleet/* read-only except AK appends).
