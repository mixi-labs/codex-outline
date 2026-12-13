#!/bin/bash
# Exercise the actual CLI without writing to the user's Git or Codex configuration.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" CODEX_HOME="$tmp/home" GIT_CONFIG_GLOBAL="$tmp/.gitconfig"
export GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 GIT_ALLOW_PROTOCOL=file
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
mkdir -p "$CODEX_HOME" "$tmp/source/.build"
cp -R scripts tests plugins .agents "$tmp/source/"
cp -R .build/dist "$tmp/source/.build/"
git init -q --bare "$tmp/market.git"
git config --global user.name 'Marketplace fixture'
git config --global user.email 'fixture@example.invalid'
git config --global url."file://$tmp/market.git".insteadOf https://github.com/mixi-labs/codex-outline.git
cd "$tmp/source"
git init -q
git remote add origin "$tmp/market.git"
git commit -qm source --allow-empty
plugin=plugins/codex-outline
manifest=$plugin/.codex-plugin/plugin.json
version=$(plutil -extract version raw "$manifest")

# Install an older marketplace snapshot, then publish the candidate over it.
cp -R .build/dist "$tmp/old"
(
  cd "$tmp/old"
  python3 - "$manifest" <<'PY'
import json, pathlib, sys
manifest = pathlib.Path(sys.argv[1])
metadata = json.loads(manifest.read_text())
metadata["version"] = "0.0.1"
manifest.write_text(json.dumps(metadata))
PY
  git init -q
  git add -f .
  git commit -qm old
  git push -q "$tmp/market.git" HEAD:refs/heads/dist
)
codex plugin marketplace add mixi-labs/codex-outline --ref dist
codex plugin add codex-outline@mixi-labs
cache="$CODEX_HOME/plugins/cache/mixi-labs/codex-outline"
test -x "$cache/0.0.1/bin/outline"
scripts/publish-dist.sh "v$version"
codex plugin marketplace upgrade mixi-labs
test -x "$cache/$version/bin/outline"
diff -qr .build/dist/"$plugin" "$cache/$version"
codex plugin remove codex-outline@mixi-labs
test ! -e "$cache/$version"
codex plugin marketplace remove mixi-labs
echo "Marketplace installation, upgrade to $version and removal OK"
