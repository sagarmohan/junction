#!/bin/bash
# Wraps build/Junction.app in a drag-to-Applications disk image: build/Junction-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-$(cat VERSION)}"
APP="build/Junction.app"
[[ -d "$APP" ]] || { echo "Missing $APP; run ./make-app.sh --no-install first" >&2; exit 1; }

STAGE="$(mktemp -d)"
ditto "$APP" "$STAGE/Junction.app"
ln -s /Applications "$STAGE/Applications"

DMG="build/Junction-${VERSION}.dmg"
rm -f "$DMG"
hdiutil create -volname "Junction ${VERSION}" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"
echo "Built: $(pwd)/$DMG"
