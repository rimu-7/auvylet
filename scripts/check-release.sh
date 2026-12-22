#!/usr/bin/env bash
# Fail before expensive builds if the version, tag or release notes disagree.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' "$ROOT/Sources/ClipCore/AuvyletInfo.swift")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$ ]] || {
  echo "Invalid release version: $VERSION" >&2; exit 1;
}
if [ -n "${1:-}" ] && [ "$1" != "v$VERSION" ]; then
  echo "Tag $1 does not match Auvylet version $VERSION" >&2; exit 1
fi
NOTES="$ROOT/docs/releases/v$VERSION.md"
test -s "$NOTES" || { echo "Missing release notes: $NOTES" >&2; exit 1; }
grep -Fxq -e "# Auvylet $VERSION" -e "# FluxBar $VERSION" "$NOTES" || { echo "Release notes heading does not match $VERSION" >&2; exit 1; }
# Browser manifests use numeric versions, even on prerelease tags.
python3 - "$ROOT" "${VERSION%%-*}" <<'PYTHON'
import json
from pathlib import Path
import sys

root, version = Path(sys.argv[1]), sys.argv[2]
for directory in ("Resources/BrowserMedia/chromium", "Resources/BrowserMedia/firefox", "setup/chromium/extension"):
    path = root / directory / "manifest.json"
    actual = json.loads(path.read_text())["version"]
    if actual != version:
        sys.exit(f"{path} has version {actual}, expected {version}")
PYTHON
printf 'Release metadata verified: Auvylet %s\n' "$VERSION"
