#!/bin/bash
# Full build pipeline: gomobile bind -> XCFramework (iOS + macOS slices), then xcodebuild.
# Run on the mini (Xcode installed). Simulator/macOS builds need no Developer Program
# for COMPILING; running a VPN (iOS device or macOS) needs a provisioning profile.
# Usage: ./build.sh [device|macos]
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export PATH="$HOME/android-build/go/bin:$PATH"

cd gomobile
go mod tidy
GOBIN="$HOME/android-build/go/bin" go install golang.org/x/mobile/cmd/gobind 2>/dev/null || true
gomobile init
gomobile bind -target=ios,iossimulator,macos -o ../ios/Frameworks/TunBridgeCore.xcframework .
cd ..

LOG="${BUILD_LOG:-$HOME/android-build/tunbridge-build.log}"

set +e
case "${1:-}" in
  device)
    xcodebuild -project ios/TunBridge.xcodeproj -scheme TunBridge \
      -destination 'generic/platform=iOS' -configuration Release build \
      CODE_SIGNING_ALLOWED=NO >"$LOG" 2>&1
    ;;
  macos)
    xcodebuild -project macos/TunBridgeMac.xcodeproj -scheme TunBridgeMac \
      -destination 'generic/platform=macOS' -configuration Debug build \
      CODE_SIGNING_ALLOWED=NO >"$LOG" 2>&1
    ;;
  *)
    xcodebuild -project ios/TunBridge.xcodeproj -scheme TunBridge \
      -destination 'generic/platform=iOS Simulator' -configuration Debug build >"$LOG" 2>&1
    ;;
esac
XB=$?
set -e
grep -E "error:|BUILD" "$LOG" | head -30 || true
echo "XCODEBUILD_EXIT=$XB (full log: $LOG)"
exit $XB
