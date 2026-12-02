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
# Sign with your Apple Development certificate if you have one (free with any Apple ID: Xcode >
# Settings > Accounts > Manage Certificates > +). macOS then remembers the permissions you give
# Radio Menu across rebuilds. Without one the app is signed ad hoc, and macOS asks again after each build.
# SIGN_IDENTITY picks a certificate by name or SHA-1 hash, or "-" for ad hoc.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ { print $2; exit }')}"
if ! codesign --force --sign "${IDENTITY:--}" "$APP" >/dev/null 2>&1; then
    echo "Signing with your certificate failed, so signing ad hoc instead." >&2
    codesign --force --sign - "$APP" >/dev/null
fi
# Tell Launch Services about the new build, so its icon shows up (in Now Playing too).
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" || true
echo "Built $APP"
