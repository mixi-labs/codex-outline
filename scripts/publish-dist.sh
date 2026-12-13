#!/bin/bash
# Run in a checked-out source repository. Never switch or force-push a branch.
set -euo pipefail
cd "$(dirname "$0")/.."
bundle="$PWD/.build/dist"
manifest=plugins/codex-outline/.codex-plugin/plugin.json
version=$(plutil -extract version raw "$bundle/$manifest")
[[ "${1:-}" == "v$version" ]] || { echo "Expected v$version" >&2; exit 1; }
cmp "$manifest" "$bundle/$manifest"
python3 tests/check-package.py "$bundle"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
parent=()
remote=$(git ls-remote --heads origin refs/heads/dist)
if [[ -n "$remote" ]]; then
  git fetch --no-tags origin refs/heads/dist
  prev=$(git rev-parse FETCH_HEAD)
  parent=(-p "$prev")
  git show "$prev:$manifest" > "$tmp/previous.json"
  old=$(plutil -extract version raw "$tmp/previous.json")
  if [[ "$old" == "$version" ]]; then
    echo "dist already has $version. Use a new version to publish changes."
    exit 0
  fi
  python3 - "$old" "$version" <<'PY'
import sys
old, new = (tuple(map(int, v.split("."))) for v in sys.argv[1:])
if new <= old:
    sys.exit("Refusing to downgrade dist")
PY
fi

# Stage the runtime allowlist in a private index, separate from the source tree.
export GIT_INDEX_FILE="$tmp/index"
git --work-tree="$bundle" add -f -- LICENSE .agents/plugins/marketplace.json \
  "$manifest" plugins/codex-outline/{.mcp.json,panel.html,bin/outline}
tree=$(git write-tree)
commit=$(git -c user.name='github-actions[bot]' \
  -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit-tree "$tree" ${parent[@]+"${parent[@]}"} -m "Codex Outline v$version" -m "Source: $(git rev-parse HEAD)")
git push origin "$commit:refs/heads/dist"
