#!/bin/bash
# Builds Radio Menu and wraps it in a .app bundle at build/Radio Menu.app
#
# Options, as environment variables:
#   UNIVERSAL=1      build for both Apple silicon and Intel Macs (for sharing; takes about twice as long)
#   VERSION=0.4.0    the version number (the app shows it, and updates compare it)
#   SIGN_IDENTITY=-  sign ad hoc instead of with your certificate (see below)
set -euo pipefail
cd "$(dirname "$0")"
ARCHS=()
if [ -n "${UNIVERSAL:-}" ]; then ARCHS=(--arch arm64 --arch x86_64); fi
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)/RadioMenu"
APP="build/Radio Menu.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/RadioMenu"
# Sparkle, which updates the app, ships as a framework next to the binary.
mkdir -p "$APP/Contents/Frameworks"
ditto "$(dirname "$BIN")/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp Info.plist "$APP/Contents/Info.plist"
if [ -n "${VERSION:-}" ]; then
    plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$VERSION" "$APP/Contents/Info.plist"
fi
# The app icon is drawn in code; render it and pack it into an .icns.
ICONSET="$(mktemp -d)/AppIcon.iconset"
"$APP/Contents/MacOS/RadioMenu" --iconset "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
# macOS 26 and later draw icons in their own shape and repaint a plain .icns dark in the dark icon style.
# So also compile the icon as an Icon Composer document, which keeps its colors and an even border there.
ICONDOC="$(mktemp -d)"
"$APP/Contents/MacOS/RadioMenu" --icon-composer "$ICONDOC/AppIcon.icon"
if xcrun actool "$ICONDOC/AppIcon.icon" --compile "$ICONDOC" --platform macosx --minimum-deployment-target 14.0 \
       --app-icon AppIcon --output-partial-info-plist "$ICONDOC/partial.plist" >/dev/null 2>&1 \
   && /usr/libexec/PlistBuddy -c "Print CFBundleIconName" "$ICONDOC/partial.plist" >/dev/null 2>&1; then
    cp "$ICONDOC/Assets.car" "$APP/Contents/Resources/Assets.car"
    plutil -insert CFBundleIconName -string AppIcon "$APP/Contents/Info.plist"
else
    echo "Couldn't compile the icon for macOS 26 and later (that needs Xcode 26 or later), so it uses the plain one." >&2
fi
rm -rf "$ICONDOC"
# Sign with your Apple Development certificate if you have one (free with any Apple ID: Xcode >
# Settings > Accounts > Manage Certificates > +). macOS then remembers the permissions you give
# Radio Menu across rebuilds. Without one the app is signed ad hoc, and macOS asks again after each build.
# SIGN_IDENTITY picks a certificate by name or SHA-1 hash, or "-" for ad hoc. Builds you share should
# be signed ad hoc: a certificate's name, which is usually your email address, is readable in the app.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ { print $2; exit }')}"
if ! codesign --force --sign "${IDENTITY:--}" "$APP" >/dev/null 2>&1; then
    echo "Signing with your certificate failed, so signing ad hoc instead." >&2
    codesign --force --sign - "$APP" >/dev/null
fi
# Tell Launch Services about the new build, so its icon shows up (in Now Playing too).
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" || true
echo "Built $APP"
