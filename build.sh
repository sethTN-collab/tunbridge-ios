#!/bin/bash
# Full iOS build pipeline: gomobile bind -> XCFramework, then xcodebuild.
# Run on the mini (Xcode installed). Simulator build needs no Developer Program.
# Usage: ./build.sh [device]
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export PATH="$HOME/android-build/go/bin:$PATH"

cd gomobile
go mod tidy
GOBIN="$HOME/android-build/go/bin" go install golang.org/x/mobile/cmd/gobind 2>/dev/null || true
gomobile init
gomobile bind -target=ios,iossimulator -o ../ios/Frameworks/TunBridgeCore.xcframework .
cd ..

if [ "${1:-}" = "device" ]; then
  xcodebuild -project ios/TunBridge.xcodeproj -scheme TunBridge \
    -destination 'generic/platform=iOS' -configuration Release build \
    CODE_SIGNING_ALLOWED=NO 2>&1 | tail -20
else
  xcodebuild -project ios/TunBridge.xcodeproj -scheme TunBridge \
    -destination 'generic/platform=iOS Simulator' -configuration Debug build 2>&1 | tail -20
fi
echo "XCODEBUILD_EXIT=$?"
