#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
APP_BUNDLE="$BUILD_DIR/AutoNet.app"

rm -rf "$BUILD_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

# Generate vermilion twin-ring iconset -> AppIcon.icns
swift "$PROJECT_DIR/generate_icon.swift" "$PROJECT_DIR/Resources"
iconutil -c icns "$PROJECT_DIR/Resources/AppIcon.iconset" -o "$PROJECT_DIR/Resources/AppIcon.icns"

SOURCES=(
  "$PROJECT_DIR/Sources/NetworkProfile.swift"
  "$PROJECT_DIR/Sources/DrComClient.swift"
  "$PROJECT_DIR/Sources/KeychainStore.swift"
  "$PROJECT_DIR/Sources/LaunchAgentManager.swift"
  "$PROJECT_DIR/Sources/MonitorService.swift"
  "$PROJECT_DIR/Sources/AppUI.swift"
  "$PROJECT_DIR/Sources/main.swift"
)

FRAMEWORKS=(
  -framework AppKit
  -framework SwiftUI
  -framework Foundation
  -framework Security
  -framework Network
  -framework Combine
  -framework CoreWLAN
)

# Compile Universal Binary (Apple Silicon arm64 + Intel x86_64)
swiftc -O -target arm64-apple-macos13.0 "${FRAMEWORKS[@]}" "${SOURCES[@]}" -o "$BUILD_DIR/AutoNet-arm64"

if swiftc -O -target x86_64-apple-macos13.0 "${FRAMEWORKS[@]}" "${SOURCES[@]}" -o "$BUILD_DIR/AutoNet-x86_64" 2>/dev/null; then
  lipo -create -output "$APP_BUNDLE/Contents/MacOS/AutoNet" "$BUILD_DIR/AutoNet-arm64" "$BUILD_DIR/AutoNet-x86_64"
  rm -f "$BUILD_DIR/AutoNet-arm64" "$BUILD_DIR/AutoNet-x86_64"
  echo "Built Universal Binary (arm64 + x86_64)"
else
  mv "$BUILD_DIR/AutoNet-arm64" "$APP_BUNDLE/Contents/MacOS/AutoNet"
  echo "Built Apple Silicon Binary (arm64)"
fi

cp "$PROJECT_DIR/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$PROJECT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

codesign --force --deep --sign - "$APP_BUNDLE"
echo "Built and signed: $APP_BUNDLE"
