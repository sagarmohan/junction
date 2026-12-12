#!/bin/bash
# Sourced by sign-and-notarize.sh and make-store-pkg.sh. Imports the certificates from
# APPLE_CERTS_P12 (base64 .p12, password APPLE_CERTS_P12_PASSWORD) into a throwaway
# keychain protected by KEYCHAIN_PASSWORD, and sets KC to its path.
# find_identity "<prefix>" prints the first signing identity whose name starts with it.

TMP="${RUNNER_TEMP:-$(mktemp -d)}"
KC="$TMP/junction-signing.keychain-db"

security delete-keychain "$KC" 2>/dev/null || true
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KC"
security set-keychain-settings -lut 21600 "$KC"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KC"
printf '%s' "$APPLE_CERTS_P12" | base64 --decode > "$TMP/certs.p12"
security import "$TMP/certs.p12" -k "$KC" -P "$APPLE_CERTS_P12_PASSWORD" \
  -T /usr/bin/codesign -T /usr/bin/productbuild -T /usr/bin/security >/dev/null
rm -f "$TMP/certs.p12"
# Apple's intermediates, in case the runner lacks them.
for ca in DeveloperIDG2CA AppleWWDRCAG3; do
  if curl -fsSL -o "$TMP/$ca.cer" "https://www.apple.com/certificateauthority/$ca.cer"; then
    security import "$TMP/$ca.cer" -k "$KC" >/dev/null 2>&1 || true
  fi
done
security set-key-partition-list -S apple-tool:,apple:,codesign:,productbuild: -s -k "$KEYCHAIN_PASSWORD" "$KC" >/dev/null
# Put it in the search list so codesign finds the chain.
security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')

# All identities (code signing and installer), names only, team ID hidden.
list_identities() {
  security find-identity -v "$KC" | sed -E 's/\(([A-Z0-9]{10})\)/(TEAM)/'
}
find_identity() {
  security find-identity -v "$KC" | awk -F'"' -v p="$1" 'index($2, p) == 1 {print $2; exit}'
}
