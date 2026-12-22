#!/usr/bin/env bash
# Validate and package Firefox and Chromium browser extensions for website download and GitHub Releases.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

DIST="$ROOT/dist"
diff -qr -x .DS_Store "$ROOT/Resources/BrowserMedia/chromium" "$ROOT/setup/chromium/extension"
mkdir -p "$DIST"

for kind in firefox chromium; do
  DIR="$ROOT/Resources/BrowserMedia/$kind"
  test -f "$DIR/manifest.json"
  python3 -m json.tool "$DIR/manifest.json" >/dev/null
  test -f "$DIR/background.js"
  test -f "$DIR/content.js"
  if command -v node >/dev/null 2>&1; then
    node --check "$DIR/background.js"
    node --check "$DIR/content.js"
  fi
done

rm -f "$DIST/auvylet-firefox-extension.zip" "$DIST/auvylet-firefox-extension.xpi" "$DIST/auvylet-chromium-extension.zip" "$DIST/auvylet-chromium-store.zip"
rm -f "$DIST/auvylet-firefox-extension.zip.sha256" "$DIST/auvylet-firefox-extension.xpi.sha256" "$DIST/auvylet-chromium-extension.zip.sha256" "$DIST/auvylet-chromium-store.zip.sha256"

(
  cd "$ROOT/Resources/BrowserMedia/firefox"
  zip -q -r "$DIST/auvylet-firefox-extension.zip" manifest.json background.js content.js icon.svg
)
cp "$DIST/auvylet-firefox-extension.zip" "$DIST/auvylet-firefox-extension.xpi"

(
  cd "$ROOT/Resources/BrowserMedia/chromium"
  zip -q -r "$DIST/auvylet-chromium-extension.zip" manifest.json background.js content.js icon-16.png icon-48.png icon-128.png
)

# Chrome Web Store requires a package without the local dev "key" field.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp "$ROOT/Resources/BrowserMedia/chromium/"{background.js,content.js,icon-16.png,icon-48.png,icon-128.png} "$STAGE/"
python3 -c '
import json, sys
src, dst = sys.argv[1], sys.argv[2]
with open(src, "r", encoding="utf-8") as f:
    data = json.load(f)
data.pop("key", None)
with open(dst, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
' "$ROOT/Resources/BrowserMedia/chromium/manifest.json" "$STAGE/manifest.json"
(
  cd "$STAGE"
  zip -q -r "$DIST/auvylet-chromium-store.zip" manifest.json background.js content.js icon-16.png icon-48.png icon-128.png
)

for artifact in auvylet-firefox-extension.zip auvylet-firefox-extension.xpi auvylet-chromium-extension.zip auvylet-chromium-store.zip; do
  (cd "$DIST" && shasum -a 256 "$artifact" > "$artifact.sha256")
  echo "Packaged dist/$artifact"
done

# Check the delivered archives, including every icon referenced by a manifest.
python3 - "$DIST" <<'PYTHON'
import json
from pathlib import Path
import sys
from zipfile import ZipFile

dist = Path(sys.argv[1])
for filename in ("auvylet-firefox-extension.zip", "auvylet-firefox-extension.xpi",
                 "auvylet-chromium-extension.zip", "auvylet-chromium-store.zip"):
    browser = "firefox" if "firefox" in filename else "chromium"
    source = Path("Resources/BrowserMedia") / browser
    manifest = json.loads((source / "manifest.json").read_bytes())
    if filename.endswith("-store.zip"):
        del manifest["key"]
    with ZipFile(dist / filename) as archive:
        if archive.testzip() or json.loads(archive.read("manifest.json")) != manifest:
            sys.exit(f"Invalid package or manifest in {filename}")
        files = {"background.js", "content.js", *manifest["icons"].values()}
        if sorted(archive.namelist()) != sorted(files | {"manifest.json"}):
            sys.exit(f"Unexpected file list in {filename}")
        for name in files:
            if archive.read(name) != (source / name).read_bytes():
                sys.exit(f"Stale file in {filename}: {name}")
PYTHON
(cd "$DIST" && shasum -a 256 -c auvylet-chromium-store.zip.sha256)
