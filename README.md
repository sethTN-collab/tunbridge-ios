# TunBridge

An independent iOS tunnel client **built on [wgtunnel/core](https://github.com/wgtunnel/core)**
(MIT-licensed). TunBridge is not affiliated with, endorsed by, or an official app of
WG Tunnel; the WG Tunnel name, logo and app IDs are trademarks of Zane Schepke and are
not used here (see their TRADEMARKS.md). All app names, icons and bundle IDs in this
repo are original to this project.

The WireGuard/AmneziaWG engine is wgtunnel/core's Go code bound via `gomobile bind`
into an XCFramework (same pattern as wireguard-apple's wireguard-go-bridge), so
upstream improvements — including core's auto-tunnel fail-over and DDNS recovery
(core >= 1.17) — carry over once the engine API is exposed in the mobile package.

## Layout
- `gomobile/` — Go module (`package mobile`) exposing Start/Stop/Status to Swift.
  `replace github.com/wgtunnel/backend => ../../wgtunnel-core/backend/native/backend`
  so it builds against the synced core checkout on every machine.
- `ios/` — Xcode project `TunBridge.xcodeproj`: target `TunBridge` (app) and
  `PacketTunnel` (NEPacketTunnelProvider extension, embeds the XCFramework).
- `build.sh` — full pipeline: gomobile bind -> ios/Frameworks/TunBridgeCore.xcframework,
  then xcodebuild.

## Build (on a Mac with Xcode; build.sh sets DEVELOPER_DIR)
  ./build.sh            # binds + builds for iOS Simulator
  ./build.sh device     # builds for a connected iPhone (needs an Apple Developer Program account)

Simulator builds need no Apple Developer Program; on-device installs / TestFlight
require one ($99/yr) because of the packet-tunnel-provider entitlement.

## License
MIT — see LICENSE. The engine code this project builds on is wgtunnel/core, MIT
License, copyright Zane Schepke; their license and copyright notices are retained
in the upstream repository.
