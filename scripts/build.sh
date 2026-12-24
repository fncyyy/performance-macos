#!/bin/bash
# Builds build/Performance.app. Works with just the Command Line Tools.
#
#   scripts/build.sh             build, signed for this Mac only
#   SIGN_ID="Developer ID Application: …" scripts/build.sh    sign for distribution
#   INSTALL=1 scripts/build.sh   also copy it to /Applications and open it
set -euo pipefail
cd "$(dirname "$0")/.."

SIGN_ID="${SIGN_ID:--}"
APP="build/Performance.app"

swift build -c release --product Performance
BIN="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Performance" "$APP/Contents/MacOS/Performance"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns LICENSE "$APP/Contents/Resources/"
# Removes the builder's local file paths from the app.
xcrun strip -S -x "$APP/Contents/MacOS/Performance"
codesign --force --options runtime --timestamp=none -s "$SIGN_ID" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"

if [[ "${INSTALL:-0}" == 1 ]]; then
    pkill -x Performance 2>/dev/null && sleep 1 || true
    rm -rf /Applications/Performance.app
    ditto "$APP" /Applications/Performance.app
    open /Applications/Performance.app
    echo "Installed /Applications/Performance.app"
fi
