#!/bin/bash
# Build a standalone Git marketplace. The development marketplace stays local.
set -euo pipefail
cd "$(dirname "$0")/.."
src=plugins/codex-outline
version=$(plutil -extract version raw "$src/.codex-plugin/plugin.json")
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || "${1:-v$version}" != "v$version" ]]; then
  echo "Expected v$version to match the manifest, got ${1:-invalid version}" >&2
  exit 1
fi

mkdir -p .build
tmp=$(mktemp -d .build/outline.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
out="$tmp/dist"
plug="$out/$src"
mkdir -p "$out/.agents/plugins" "$plug/.codex-plugin" "$plug/bin"
cp LICENSE "$out/"
cp "$src/.codex-plugin/plugin.json" "$plug/.codex-plugin/"
cp "$src/.mcp.json" "$src/panel.html" "$plug/"
python3 - "$out" <<'PY'
import json, pathlib, sys
path = pathlib.Path('.agents/plugins/marketplace.json')
market = json.loads(path.read_text())
market['name'] = 'mixi-labs'
market['interface']['displayName'] = 'Mixi Labs'
(pathlib.Path(sys.argv[1]) / path).write_text(json.dumps(market, indent=2) + '\n')
PY

xcrun swiftc -swift-version 5 "$src/src/Transcript.swift" tests/turn-selection.swift -o "$tmp/check-turns"
"$tmp/check-turns"

xcrun swiftc -swift-version 5 "$src/src/Transcript.swift" "$src/src/OutlineStore.swift" \
  tests/outline-store.swift -o "$tmp/check-store"
"$tmp/check-store"

for arch in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -O -target "$arch-apple-macos13.0" \
    "$src/src/"*.swift -o "$tmp/outline-$arch"
done
bin="$plug/bin/outline"
xcrun lipo -create "$tmp/outline-arm64" "$tmp/outline-x86_64" -output "$bin"
chmod 755 "$bin"
codesign --force --sign - --identifier io.github.mixi-labs.codex-outline "$bin"
python3 tests/check-package.py "$out"
rm -rf .build/dist
mv "$out" .build/dist
echo "Built codex-outline $version in .build/dist"
