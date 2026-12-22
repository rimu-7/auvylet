#!/usr/bin/env bash
# Publish only after every installer/update asset has reached a draft release.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TAG="${1:?Usage: publish-release.sh vX.Y.Z}"
bash "$ROOT/scripts/check-release.sh" "$TAG"
NOTES="$ROOT/docs/releases/$TAG.md"
VERIFIED="$(python3 "$ROOT/scripts/verify-assets.py" "$ROOT/dist")"
FILES=()
while IFS= read -r file; do FILES+=("$file"); done <<< "$VERIFIED"
if DRAFT="$(gh release view "$TAG" --json isDraft --jq .isDraft 2>/dev/null)"; then
  if [ "$DRAFT" = false ]; then
    echo "$TAG is already published; preserving its assets and release notes."
    exit 0
  fi
  gh release edit "$TAG" --notes-file "$NOTES"
else
  OPTIONS=(--draft --verify-tag --title "Auvylet ${TAG#v}" --notes-file "$NOTES")
  if [[ "$TAG" == *-* ]]; then OPTIONS+=(--prerelease); fi
  gh release create "$TAG" "${OPTIONS[@]}"
fi
gh release upload "$TAG" "${FILES[@]}" --clobber
gh release view "$TAG" --json assets | python3 "$ROOT/scripts/verify-assets.py" "$ROOT/dist" --remote
OPTIONS=(--draft=false)
if [[ "$TAG" == *-* ]]; then OPTIONS+=(--prerelease --latest=false); else OPTIONS+=(--prerelease=false --latest); fi
gh release edit "$TAG" "${OPTIONS[@]}"
