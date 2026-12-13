#!/bin/bash
# Optional Developer ID signing for ephemeral GitHub-hosted macOS runners.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${APPLE_CERTIFICATE_BASE64:?}" "${APPLE_CERTIFICATE_PASSWORD:?}"
: "${APPLE_API_KEY_BASE64:?}" "${APPLE_API_KEY_ID:?}" "${APPLE_API_ISSUER:?}"
umask 077
tmp=$(mktemp -d)
keychain="$tmp/release.keychain-db"
cleanup() {
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT
password=$(openssl rand -hex 24)
printf '%s' "$APPLE_CERTIFICATE_BASE64" | base64 -D > "$tmp/certificate.p12"
printf '%s' "$APPLE_API_KEY_BASE64" | base64 -D > "$tmp/key.p8"
security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$tmp/certificate.p12" -k "$keychain" -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
identity=$(security find-identity -v -p codesigning "$keychain" | awk '/Developer ID Application:/ {print $2}')
[[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo "Expected one Developer ID Application identity" >&2; exit 1; }
bin=.build/dist/plugins/codex-outline/bin/outline
codesign --force --keychain "$keychain" --sign "$identity" --options runtime --timestamp \
  --identifier io.github.mixi-labs.codex-outline "$bin"
codesign --verify --strict --all-architectures "$bin"
ditto -c -k --keepParent "$bin" "$tmp/outline.zip"
xcrun notarytool submit "$tmp/outline.zip" --wait --output-format json \
  --key "$tmp/key.p8" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER" > "$tmp/status.json"
cat "$tmp/status.json"
[[ $(plutil -extract status raw "$tmp/status.json") == Accepted ]]
