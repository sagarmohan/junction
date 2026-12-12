#!/bin/bash
# Signs build/Junction.app with Developer ID (hardened runtime), wraps it in a .dmg,
# notarises the .dmg with Apple and staples the ticket. Used by CI; run after
# ./make-app.sh --no-install.
#
# Needs these environment variables (GitHub secrets in CI):
#   APPLE_CERTS_P12            base64 of a .p12 holding the Developer ID Application cert
#   APPLE_CERTS_P12_PASSWORD   its password
#   KEYCHAIN_PASSWORD          any text; protects the throwaway keychain
#   ASC_KEY_ID, ASC_ISSUER_ID  App Store Connect API key
#   ASC_KEY_P8                 base64 of the key's .p8 file
# Optional: SKIP_NOTARIZE=1 signs only.
# Optional: SANDBOX_TEST=1 (with APPLE_TEAM_ID) signs an APP_STORE build with the store's
#   sandbox entitlements, so the App Store version can be tried on a Mac before submitting.
#   It leaves out the two entitlements that need a provisioning profile
#   (application-identifier, team-identifier); everything else matches the store build.
set -euo pipefail
cd "$(dirname "$0")/.."

# Report every missing value at once (names only, never values).
missing=()
need=(APPLE_CERTS_P12 APPLE_CERTS_P12_PASSWORD KEYCHAIN_PASSWORD)
[[ "${SANDBOX_TEST:-0}" == "1" ]] && need+=(APPLE_TEAM_ID)
[[ "${SKIP_NOTARIZE:-0}" == "1" ]] || need+=(ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8)
for v in "${need[@]}"; do [[ -n "${!v:-}" ]] || missing+=("$v"); done
if (( ${#missing[@]} )); then
  echo "These repository secrets are missing or empty: ${missing[*]}" >&2
  echo "Add them under Settings > Secrets and variables > Actions > Repository secrets." >&2
  exit 1
fi

VERSION="${VERSION:-$(cat VERSION)}"
APP="build/Junction.app"
DMG="build/Junction-${VERSION}.dmg"
[[ "${SANDBOX_TEST:-0}" == "1" ]] && DMG="build/Junction-${VERSION}-sandbox-test.dmg"
[[ -d "$APP" ]] || { echo "Missing $APP; run ./make-app.sh --no-install first" >&2; exit 1; }

source scripts/signing-keychain.sh

IDENTITY="$(security find-identity -v -p codesigning "$KC" | awk -F'"' '/Developer ID Application/ {print $2; exit}')"
if [[ -z "$IDENTITY" ]]; then
  echo "No Developer ID Application identity in the .p12. Identities found:" >&2
  security find-identity -v -p codesigning "$KC" | sed -E 's/\(([A-Z0-9]{10})\)/(TEAM)/' >&2
  exit 1
fi
echo "Signing with a Developer ID Application identity."

# --- Sign inside-out with the hardened runtime ----------------------------------------
sign() { codesign --force --options runtime --timestamp --keychain "$KC" -s "$IDENTITY" "$@"; }
if [[ "${SANDBOX_TEST:-0}" == "1" ]]; then
  ENT="$TMP/entitlements"; mkdir -p "$ENT"
  for f in Junction junction-mcp; do
    sed "s/__TEAM_ID__/${APPLE_TEAM_ID}/g" "Resources/store/$f.entitlements" > "$ENT/$f.entitlements"
    /usr/libexec/PlistBuddy -c "Delete :com.apple.application-identifier" "$ENT/$f.entitlements" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Delete :com.apple.developer.team-identifier" "$ENT/$f.entitlements" 2>/dev/null || true
    plutil -lint "$ENT/$f.entitlements" >/dev/null
  done
  sign --identifier com.junctionprint.junction.mcp --entitlements "$ENT/junction-mcp.entitlements" "$APP/Contents/MacOS/junction-mcp"
  sign --entitlements "$ENT/Junction.entitlements" "$APP"
  echo "Sandbox test entitlements:"
  codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -convert xml1 -o - - | sed -E "s/${APPLE_TEAM_ID}/TEAM/g"
else
  sign "$APP/Contents/MacOS/junction-mcp"
  sign "$APP"
fi
codesign --verify --strict --deep --verbose=2 "$APP"
codesign -dv --verbose=2 "$APP" 2>&1 | grep -E "^(Identifier|Format|flags|Runtime|Timestamp)" || true

# --- Disk image ----------------------------------------------------------------------
./scripts/make-dmg.sh
[[ "${SANDBOX_TEST:-0}" == "1" ]] && mv -f "build/Junction-${VERSION}.dmg" "$DMG"
sign "$DMG"
codesign --verify --verbose=2 "$DMG"

if [[ "${SKIP_NOTARIZE:-0}" == "1" ]]; then
  echo "Signed (not notarised): $DMG"
  exit 0
fi

# --- Notarise and staple ------------------------------------------------------------
KEY="$TMP/AuthKey_${ASC_KEY_ID}.p8"
printf '%s' "$ASC_KEY_P8" | base64 --decode > "$KEY"
NOTARY=(--key "$KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")

echo "Submitting $DMG to Apple's notary service (usually a few minutes)..."
xcrun notarytool submit "$DMG" "${NOTARY[@]}" --wait --timeout 45m --output-format json > "$TMP/notary.json" || true
cat "$TMP/notary.json"; echo
STATUS="$(/usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$TMP/notary.json" 2>/dev/null || true)"
SUB_ID="$(/usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$TMP/notary.json" 2>/dev/null || true)"
if [[ "$STATUS" != "Accepted" ]]; then
  echo "Notarisation status: ${STATUS:-unknown}" >&2
  [[ -n "$SUB_ID" ]] && xcrun notarytool log "$SUB_ID" "${NOTARY[@]}" >&2 || true
  rm -f "$KEY"
  exit 1
fi
rm -f "$KEY"

xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
echo "Signed, notarised and stapled: $DMG"
