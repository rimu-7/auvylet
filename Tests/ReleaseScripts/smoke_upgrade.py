"""Exercise the packaged clip tool with a disposable GitHub-hosted macOS account."""

import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys


if (sys.platform != "darwin" or os.getenv("GITHUB_ACTIONS") != "true"
        or os.getenv("AUVYLET_RUNNER") != "github-hosted"):
    sys.exit("Run this only on a fresh GitHub-hosted macOS runner.")

tool = Path("dist/Auvylet.app/Contents/MacOS/clip").resolve(strict=True)
database = Path.home() / "Library/Application Support/ClipSuite/clips.db"
database.parent.mkdir(parents=True, exist_ok=True)
database.touch(exist_ok=False)
marker = "AuvyletMigrationFixture"

# The first migration accepts an existing legacy clip_items table.
db = sqlite3.connect(database)
with db:
    db.executescript("""
        CREATE TABLE clip_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT, content TEXT NOT NULL,
            contentHash TEXT NOT NULL UNIQUE, charCount INTEGER NOT NULL, lineCount INTEGER NOT NULL,
            sourceAppBundleId TEXT, sourceAppName TEXT, copyCount INTEGER NOT NULL DEFAULT 1,
            isPinned BOOLEAN NOT NULL DEFAULT 0, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL
        );
    """)
    db.execute("""
        INSERT INTO clip_items (id, content, contentHash, charCount, lineCount, copyCount, isPinned, createdAt, updatedAt)
        VALUES (77, ?, 'legacy', ?, 1, 3, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    """, (marker, len(marker)))
db.close()

# A second process must retrieve the same key from the runner's login Keychain.
for _ in range(2):
    rows = json.loads(subprocess.check_output(
        [tool, "list", "--pinned", "--search", marker, "--json"], timeout=45
    ))
    if (len(rows) != 1 or rows[0]["id"] != 77 or rows[0]["previewText"] != marker
            or not rows[0]["isPinned"] or rows[0]["copyCount"] != 3):
        sys.exit("Packaged clip did not preserve the pinned search result")
for path in database.parent.glob("clips.db*"):
    if marker.encode() in path.read_bytes():
        sys.exit(f"Fixture still visible on disk in {path.name}")
print("Packaged clip migrated, searched and reopened the fixture with Keychain access.")
