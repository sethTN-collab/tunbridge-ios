# wgtunnel-ios

iOS client for WG Tunnel (wgtunnel/core). App-side scope: SwiftUI app + Packet Tunnel
provider extension; the WireGuard/AmneziaWG engine is wgtunnel-core's Go code bound via
`gomobile bind` into an XCFramework (same pattern as wireguard-apple's wireguard-go-bridge).

Fail-over and DDNS recovery come from core itself (wgtunnel/core >= 1.17, auto-tunnel
fail-over), so they are available here once the core engine API is wired into the
mobile package.

## Layout
- `gomobile/` — Go module (`package mobile`) exposing Start/Stop/Status to Swift.
  `replace github.com/wgtunnel/backend => ../../wgtunnel-core/backend/native/backend`
  so it builds against the synced core checkout on every machine.
- `ios/` — Xcode project `WGTunnel.xcodeproj`: target `WGTunnel` (app) and
  `PacketTunnel` (NEPacketTunnelProvider extension, embeds the XCFramework).
- `build.sh` — full pipeline: gomobile bind -> ios/Frameworks/WgtunnelCore.xcframework,
  then xcodebuild.

## Build (on the mini; Xcode 27 installed, DEVELOPER_DIR set by build.sh)
  ./build.sh            # binds + builds for iOS Simulator
  ./build.sh device     # builds for a connected iPhone (needs Apple Developer Program)

No Apple Developer Program needed for simulator builds; $99/yr enrollment is only
required for on-device installs / TestFlight.
