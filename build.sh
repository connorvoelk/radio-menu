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
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
