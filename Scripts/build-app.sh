#!/bin/bash
# Builds dist/Soundtacle.app.
# Usage: Scripts/build-app.sh [debug|release]
#
# A release build runs on Apple silicon and Intel. Set SIGN_IDENTITY to sign
# with a certificate from the keychain instead of ad hoc.
set -euo pipefail

cd "$(dirname "$0")/.."

# The Command Line Tools alone cannot build this; use Xcode when they are selected.
if [ -z "${DEVELOPER_DIR:-}" ] && [[ "$(xcode-select -p 2>/dev/null)" != *.app/Contents/Developer ]] \
    && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

NAME="Soundtacle"
BUNDLE_ID="app.soundtacle.mac"
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
CONFIG="${1:-release}"

ARGUMENTS=(-c "$CONFIG")
if [ "$CONFIG" = "release" ]; then
    ARGUMENTS+=(--arch arm64 --arch x86_64)
fi
swift build "${ARGUMENTS[@]}"
BIN_DIR="$(swift build "${ARGUMENTS[@]}" --show-bin-path)"

APP="$PWD/dist/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$NAME" "$APP/Contents/MacOS/$NAME"
if [ "$CONFIG" = "release" ]; then
    # Debug symbols contain the paths of the build machine.
    strip -S "$APP/Contents/MacOS/$NAME"
fi

# Compiles the layered icon with its dark, clear and tinted versions.
SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT
if ! xcrun actool Assets/AppIcon.icon --compile "$APP/Contents/Resources" \
    --app-icon AppIcon --platform macosx --minimum-deployment-target 26.0 \
    --output-partial-info-plist "$SCRATCH/icon.plist" > "$SCRATCH/actool.log" 2>&1; then
    cat "$SCRATCH/actool.log" >&2
    exit 1
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>$NAME</string>
    <key>CFBundleExecutable</key>
    <string>$NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Soundtacle needs this to set the volume of each app.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>© 2026 Koro</string>
</dict>
</plist>
PLIST

codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP $VERSION ($CONFIG)"
