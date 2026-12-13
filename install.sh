#!/bin/bash
# Developer install from a source checkout. See README for the prebuilt release.
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
plug="$root/plugins/codex-outline"
cli="$(command -v codex || true)"
if [[ -z "$cli" ]]; then cli=/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex; fi
if [[ ! -x "$cli" ]] || ! "$cli" plugin marketplace add --help >/dev/null; then
  echo "Install a Codex CLI with plugin marketplace support." >&2
  exit 1
fi
mkdir -p "$plug/bin"
tmp=$(mktemp -d "$plug/bin/build.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 5 -O "$plug/src/"*.swift -o "$tmp/outline"
mv "$tmp/outline" "$plug/bin/outline"
rmdir "$tmp"
"$cli" plugin marketplace add "$root"
"$cli" plugin add codex-outline@outline-local
