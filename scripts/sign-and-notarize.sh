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
set -euo pipefail
cd "$(dirname "$0")/.."

# Report every missing value at once (names only, never values).
missing=()
need=(APPLE_CERTS_P12 APPLE_CERTS_P12_PASSWORD KEYCHAIN_PASSWORD)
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
[[ -d "$APP" ]] || { echo "Missing $APP; run ./make-app.sh --no-install first" >&2; exit 1; }

TMP="${RUNNER_TEMP:-$(mktemp -d)}"
KC="$TMP/junction-signing.keychain-db"

# --- Throwaway keychain with the certificates -------------------------------------------
security delete-keychain "$KC" 2>/dev/null || true
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KC"
security set-keychain-settings -lut 21600 "$KC"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KC"
printf '%s' "$APPLE_CERTS_P12" | base64 --decode > "$TMP/certs.p12"
security import "$TMP/certs.p12" -k "$KC" -P "$APPLE_CERTS_P12_PASSWORD" \
  -T /usr/bin/codesign -T /usr/bin/productbuild -T /usr/bin/security >/dev/null
rm -f "$TMP/certs.p12"
# Apple's Developer ID intermediate, in case the runner lacks it.
if curl -fsSL -o "$TMP/DeveloperIDG2CA.cer" https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer; then
  security import "$TMP/DeveloperIDG2CA.cer" -k "$KC" >/dev/null 2>&1 || true
fi
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KC" >/dev/null
# Put it in the search list so codesign finds the chain.
security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')

IDENTITY="$(security find-identity -v -p codesigning "$KC" | awk -F'"' '/Developer ID Application/ {print $2; exit}')"
if [[ -z "$IDENTITY" ]]; then
  echo "No Developer ID Application identity in the .p12. Identities found:" >&2
  security find-identity -v -p codesigning "$KC" | sed -E 's/\(([A-Z0-9]{10})\)/(TEAM)/' >&2
  exit 1
fi
echo "Signing with a Developer ID Application identity."

# --- Sign inside-out with the hardened runtime ----------------------------------------
sign() { codesign --force --options runtime --timestamp --keychain "$KC" -s "$IDENTITY" "$@"; }
sign "$APP/Contents/MacOS/junction-mcp"
sign "$APP"
codesign --verify --strict --deep --verbose=2 "$APP"
codesign -dv --verbose=2 "$APP" 2>&1 | grep -E "^(Identifier|Format|flags|Runtime|Timestamp)" || true

# --- Disk image ----------------------------------------------------------------------
./scripts/make-dmg.sh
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
