#!/bin/bash
# Builds Junction in release mode, wraps it in Junction.app and installs it in /Applications.
#   ./make-app.sh             build and install to /Applications
#   ./make-app.sh --no-install   only build ./build/Junction.app
set -euo pipefail
cd "$(dirname "$0")"

INSTALL=1
[[ "${1:-}" == "--no-install" ]] && INSTALL=0

VERSION="${VERSION:-$(cat VERSION)}"
# Build number: the number of commits, so every pushed change counts as a build.
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

# Extra compiler flags, e.g. SWIFT_FLAGS="-Xswiftc -DAPP_STORE" for the App Store build.
swift build -c release ${SWIFT_FLAGS:-}
BIN_DIR="$(swift build -c release ${SWIFT_FLAGS:-} --show-bin-path)"
BIN="$BIN_DIR/Junction"

APP="build/Junction.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Junction"
# MCP server for Claude Desktop / Claude Code (adds G-code to the queue)
cp "$BIN_DIR/JunctionMCP" "$APP/Contents/MacOS/junction-mcp"
cp Resources/AppIcon.icns Resources/MenuBarIconTemplate.png Resources/MenuBarIconTemplate@2x.png "$APP/Contents/Resources/"
# Documents shown in the About window
# Base Ender 3 V2 slicing profile, used by the Slice window
cp ender3v2_bltouch_dd_pla.ini "$APP/Contents/Resources/"
# Sample print for Help › Try a Sample Print (a 20 mm cube, Ender 3 V2 profile)
cp Resources/samples/Sample-20mm-cube.gcode "$APP/Contents/Resources/"
# Privacy manifest: no data collected; reasons for the required-reason APIs used
cp Resources/PrivacyInfo.xcprivacy "$APP/Contents/Resources/"
cp CHANGELOG.md docs/WHATS-NEW.md docs/USER-GUIDE.md docs/STORY.md docs/ROADMAP.md "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Junction</string>
  <key>CFBundleDisplayName</key><string>Junction</string>
  <key>CFBundleIdentifier</key><string>com.junctionprint.junction</string>
  <key>CFBundleExecutable</key><string>Junction</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>ITSAppUsesNonExemptEncryption</key><false/>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>com.junctionprint.junction.queue</string>
      <key>CFBundleURLSchemes</key><array><string>junction</string></array>
    </dict>
  </array>
  <key>UTImportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.junctionprint.gcode</string>
      <key>UTTypeDescription</key><string>G-code</string>
      <key>UTTypeConformsTo</key><array><string>public.plain-text</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>gcode</string><string>gco</string><string>g</string></array></dict>
    </dict>
  </array>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>G-code</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Default</string>
      <key>LSItemContentTypes</key><array><string>com.junctionprint.gcode</string></array>
    </dict>
  </array>
  <key>NSHumanReadableCopyright</key><string>Junction is not affiliated with Creality or Anthropic.</string>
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
  touch "$DEST"   # nudge Finder and the Dock to pick up a new icon
  echo "Installed: $DEST"
fi
