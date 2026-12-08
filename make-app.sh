#!/bin/bash
# Builds Junction in release mode, wraps it in Junction.app and installs it in /Applications.
#   ./make-app.sh             build and install to /Applications
#   ./make-app.sh --no-install   only build ./build/Junction.app
set -euo pipefail
cd "$(dirname "$0")"

INSTALL=1
[[ "${1:-}" == "--no-install" ]] && INSTALL=0

VERSION="${VERSION:-$(cat VERSION)}"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Junction"

APP="build/Junction.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Junction"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Junction</string>
  <key>CFBundleDisplayName</key><string>Junction</string>
  <key>CFBundleIdentifier</key><string>com.sagarmohan.junction</string>
  <key>CFBundleExecutable</key><string>Junction</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep -s - "$APP"
echo "Built: $(pwd)/$APP"

if [[ $INSTALL -eq 1 ]]; then
  DEST="/Applications/Junction.app"
  # Quit a running copy so the new one replaces it cleanly.
  pkill -x Junction 2>/dev/null && sleep 1 || true
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  echo "Installed: $DEST"
fi
