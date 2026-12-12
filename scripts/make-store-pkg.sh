#!/bin/bash
# Builds the Mac App Store version of Junction: compiled with APP_STORE, sandboxed,
# signed with Apple Distribution, wrapped in a signed installer package
# (build/Junction-<version>.pkg) and, with --upload, sent to App Store Connect.
#
# Needs (GitHub secrets in CI):
#   APPLE_CERTS_P12, APPLE_CERTS_P12_PASSWORD, KEYCHAIN_PASSWORD   certificates (see signing-keychain.sh)
#   APPLE_TEAM_ID                                                    10-character team ID
#   MAS_PROVISION_PROFILE        base64 of the Mac App Store provisioning profile for com.junctionprint.junction
#   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8                            only with --upload
set -euo pipefail
cd "$(dirname "$0")/.."

UPLOAD=0
[[ "${1:-}" == "--upload" ]] && UPLOAD=1

missing=()
need=(APPLE_CERTS_P12 APPLE_CERTS_P12_PASSWORD KEYCHAIN_PASSWORD APPLE_TEAM_ID MAS_PROVISION_PROFILE)
(( UPLOAD )) && need+=(ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8)
for v in "${need[@]}"; do [[ -n "${!v:-}" ]] || missing+=("$v"); done
if (( ${#missing[@]} )); then
  echo "These repository secrets are missing or empty: ${missing[*]}" >&2
  exit 1
fi

VERSION="${VERSION:-$(cat VERSION)}"
APP="build/Junction.app"
PKG="build/Junction-${VERSION}.pkg"

# --- Build the store flavour ---------------------------------------------------------
SWIFT_FLAGS="-Xswiftc -DAPP_STORE" ./make-app.sh --no-install
/usr/libexec/PlistBuddy -c "Add :JunctionAppGroup string ${APPLE_TEAM_ID}.com.junctionprint.junction" "$APP/Contents/Info.plist"

source scripts/signing-keychain.sh

APP_ID="$(find_identity "Apple Distribution")"
[[ -n "$APP_ID" ]] || APP_ID="$(find_identity "3rd Party Mac Developer Application")"
PKG_ID="$(find_identity "3rd Party Mac Developer Installer")"
[[ -n "$PKG_ID" ]] || PKG_ID="$(find_identity "Mac Installer Distribution")"
if [[ -z "$APP_ID" || -z "$PKG_ID" ]]; then
  echo "Need an Apple Distribution and a Mac Installer Distribution certificate. Found:" >&2
  list_identities >&2
  exit 1
fi

# --- Provisioning profile and entitlements --------------------------------------------
printf '%s' "$MAS_PROVISION_PROFILE" | base64 --decode > "$APP/Contents/embedded.provisionprofile"
ENT="$TMP/entitlements"
mkdir -p "$ENT"
for f in Junction junction-mcp; do
  sed "s/__TEAM_ID__/${APPLE_TEAM_ID}/g" "Resources/store/$f.entitlements" > "$ENT/$f.entitlements"
  plutil -lint "$ENT/$f.entitlements" >/dev/null
done

# --- Sign inside-out ---------------------------------------------------------------
codesign --force --timestamp --options runtime --keychain "$KC" -s "$APP_ID" \
  --identifier com.junctionprint.junction.mcp \
  --entitlements "$ENT/junction-mcp.entitlements" "$APP/Contents/MacOS/junction-mcp"
codesign --force --timestamp --options runtime --keychain "$KC" -s "$APP_ID" \
  --entitlements "$ENT/Junction.entitlements" "$APP"
codesign --verify --strict --deep --verbose=2 "$APP"
echo "Entitlements of the app:"
codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -convert xml1 -o - - | sed -E "s/${APPLE_TEAM_ID}/TEAM/g"

# --- Installer package -------------------------------------------------------------
rm -f "$PKG"
productbuild --component "$APP" /Applications --sign "$PKG_ID" --keychain "$KC" "$PKG"
pkgutil --check-signature "$PKG" | sed -E "s/${APPLE_TEAM_ID}/TEAM/g"
echo "Built: $PKG"

if (( ! UPLOAD )); then exit 0; fi

# --- Upload to App Store Connect ------------------------------------------------------
KEYDIR="$HOME/.appstoreconnect/private_keys"
mkdir -p "$KEYDIR"
printf '%s' "$ASC_KEY_P8" | base64 --decode > "$KEYDIR/AuthKey_${ASC_KEY_ID}.p8"
trap 'rm -f "$KEYDIR/AuthKey_${ASC_KEY_ID}.p8"' EXIT
xcrun altool --validate-app -f "$PKG" -t macos --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
xcrun altool --upload-app -f "$PKG" -t macos --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
echo "Uploaded $PKG to App Store Connect. It appears under TestFlight / the version's Build section after processing."
