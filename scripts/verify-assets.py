"""Validate the exact public download set locally and on a GitHub draft."""

import argparse
import hashlib
import json
from pathlib import Path
import sys


ARCHIVES = (
    "Auvylet.dmg", "Auvylet.zip", "FluxBar.dmg", "FluxBar.zip",
    "auvylet-firefox-extension.zip", "auvylet-firefox-extension.xpi",
    "auvylet-chromium-extension.zip",
)


def verify(folder, remote):
    expected = {}
    for name in ARCHIVES:
        archive = folder / name
        checksum = folder / (name + ".sha256")
        for path in (archive, checksum):
            if not path.is_file() or path.stat().st_size == 0:
                sys.exit(f"Missing release asset: {path}")
            digest = hashlib.sha256()
            with path.open("rb") as stream:
                for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(chunk)
            expected[path.name] = digest.hexdigest()
        if checksum.read_bytes() != f"{expected[name]}  {name}\n".encode():
            sys.exit(f"Invalid checksum for {name}")
    if remote:
        assets = json.load(sys.stdin)["assets"]
        if len(assets) != len(expected) or {asset["name"] for asset in assets} != set(expected):
            sys.exit("Draft asset names differ from the verified release set")
        for asset in assets:
            name = asset["name"]
            if asset["state"] != "uploaded" or asset.get("digest") != "sha256:" + expected[name]:
                sys.exit(f"Incomplete upload or digest mismatch for {name}")
    for name in expected:
        print(folder / name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--remote", action="store_true", help="Read gh release view --json assets from stdin")
    args = parser.parse_args()
    verify(args.folder, args.remote)
