#!/bin/bash
# Builds Radio Wheel and wraps it in a .app bundle at build/Radio Wheel.app
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP="build/Radio Wheel.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/RadioWheel "$APP/Contents/MacOS/RadioWheel"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
