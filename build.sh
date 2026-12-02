#!/bin/bash
# Builds Radio Menu and wraps it in a .app bundle at build/Radio Menu.app
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP="build/Radio Menu.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/RadioMenu "$APP/Contents/MacOS/RadioMenu"
cp Info.plist "$APP/Contents/Info.plist"
# The app icon is drawn in code; render it and pack it into an .icns.
ICONSET="$(mktemp -d)/AppIcon.iconset"
.build/release/RadioMenu --iconset "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
