# Notch integrations

Agenda and download processing happen locally. This build no longer reads Notification Center or displays local event and reminder banners.

## Meetings and reminders

Click **Connect Calendars** and **Connect Reminders** separately. EventKit reads accounts already configured in macOS Calendar/Reminders; FluxBar does not connect directly to Google or Microsoft. It requests full read access on macOS 14 and later and the legacy read permission on macOS 13. It never edits an event or marks a reminder complete.

The agenda includes remaining events today and tomorrow, plus incomplete reminders due through tomorrow (including overdue reminders). Join recognizes HTTPS/HTTP meeting links in an event’s URL, location or notes for Zoom, Google Meet, Microsoft Teams and Webex. It validates host boundaries before offering Join.

Calendar changes and a 30-second refresh update the agenda.

## Progress from scripts and apps

Any script or app can report progress via URL scheme or by writing an atomic JSON file:

```bash
open -g "auvylet://progress?id=export&title=Video%20export&value=42"   # 42%
open -g "auvylet://progress?id=export&done=1"                            # finished
# or use the helper:
scripts/auvylet-progress export "Video export" 42
scripts/auvylet-progress export done
```

(`notchall://progress?...` and `scripts/notchall-progress` are also supported as aliases.)

Alternatively, write one JSON file per task in:

```
~/Library/Application Support/FluxBar/Progress/<task>.json
```

Example:

```json
{
  "id": "video-export",
  "title": "Exporting holiday video",
  "fraction": 0.42,
  "detail": "Frame 420 of 1000",
  "status": "running",
  "updatedAt": "2026-12-19T10:00:00Z"
}
```

`id`, `title` and `status` are required. `status` is `running`, `paused`, `completed`, `failed` or `cancelled`. `fraction` is a number from 0 to 1, or omitted/null for an indeterminate task. `detail`, ISO 8601 `updatedAt` and `filePath` are optional. A file path enables **Show in Finder**.

Omit unknown measurements. JSON also accepts `null` for these fields.

| URL parameter | JSON field | Accepted measurement |
| --- | --- | --- |
| `received` or `loaded` | `bytesCompleted` | Integer from 0 through 9,223,372,036,854,775,807 |
| `total` | `bytesTotal` | Same range as `bytesCompleted` |
| `speed` | `speedBytesPerSec` | Finite, nonnegative bytes per second below 2⁶³ after conversion to Double |

A malformed measurement or an out-of-range byte count or speed rejects the URL update and leaves the last saved task intact. URL fractions and percentages are clamped to 0–100% when finite. Invalid JSON files are skipped and reported by filename. Other tasks continue to load.

Use atomic writes: write a temporary file in the same directory, then rename over the JSON file, so FluxBar cannot read a partially written document. Files are checked every two seconds, limited to 100 files and 64 KB per file. Files last modified over a day ago are ignored. Producers remove their file when the task no longer needs to appear. The panel’s hide button hides a task for the current FluxBar session without deleting the producer’s file.

## Browser downloads

**Watch browser downloads in Downloads** is enabled by default. Turn it off in Progress to stop scanning. The scanner checks recent partial downloads in your Downloads folder. For total sizes it can read Safari package metadata and query local Chromium History or Firefox `places.sqlite` databases in read-only mode for the matching download. If no total is available, the task shows the bytes transferred. Browser downloads disappear when their partial files are renamed or removed.

## Implementation hooks

The notch starts `NotchEventsStore.shared.start()` and `NotchProgressStore.shared.start()`. Calendar and reminder access are requested separately when you connect each integration.

See [Apple’s EventKit access migration](https://developer.apple.com/documentation/technotes/tn3153-adopting-api-changes-for-eventkit-in-ios-macos-and-watchos).
