# Auvylet notch workspace

Hover at the top center of your display to open Auvylet. Move away to close it, pin it to keep it open, or press Escape to close. The default global shortcut, **⌘⌥Space**, opens Clipboard with keyboard focus. Finder, Spotlight and `flux open` open Home. On a Mac without a camera notch, the workspace sits at the top center of the first display. On multiple displays, it prefers the display with a camera housing and follows display configuration changes.

The compact notch stays black around the camera. The expanded panel uses a tinted glass background. Reduce Motion suppresses the expansion and tab animations. Leaving its bounds closes the panel after 350 ms, even while the pointer keeps moving; keyboard opens wait for the pointer to enter before applying this rule. Clipboard, Battery and Keep Awake have moved into its tabs. **Internet speed is the only Auvylet menu bar item**, and has a separate visibility preference. Use the gear to open Settings. More contains Note, Favorites, Agenda, Progress, Keep Awake and Menu Bar.

## Appearance

Choose **Settings → Background blur** or **Advanced settings → Appearance**. Move toward Clear for less blur or Frosted for more. The slider changes the mix of live macOS material and tint behind the content. It runs from 0% to 100% in 5% steps and saves changes on this Mac. **Reset** restores 75%. Reduce Transparency and Increase Contrast take priority and disable the slider while active. **Advanced settings** also opens module controls, Network refresh timing and the Caffeine battery safeguard.

## Tabs

| Tab | Behavior |
| --- | --- |
| Home | Media, live CPU/RAM/battery and quick actions |
| Clipboard | Search, pinned clips, grouped recent clips, type and size filters, multiple selection and expandable previews |
| Network | Download and upload rates, throughput chart, session, daily and monthly totals, meter preferences and resets |
| Shelf | File drops, screenshots, thumbnail grid, Quick Look, multiple selection, AirDrop and folders |
| Note | Automatically saved scratchpad and optional Apple Notes sync |
| Timer | Custom timers, Pomodoro, named tasks, looping sounds, custom audio, stop and snooze |
| Favorites | Drop apps, folders or files; open with one click |
| Agenda | Today/tomorrow calendars, reminders and meeting Join links |
| Progress | Browser partial downloads and local script/app progress |
| Battery | Existing battery information, helper setup and charge limits |
| Keep Awake | 15 min, 30 min, 1 h, 2 h, 5 h or until stopped, with existing battery safeguard |
| Menu Bar | Find and activate icons exposed by other apps through macOS Accessibility |
| Settings | Background blur, advanced settings, hover, login, menu bar visibility, network monitoring, global shortcut, history limits, ignored apps and updates |

Compact mode shows media artwork/playback animation, a timer countdown, active Keep Awake and camera/microphone indicators. Volume changes show a transient bar. Hardware brightness keys show increase/decrease feedback. Alarms open the Timer tab; only the Pin button keeps the panel pinned. File drags keep the source view alive until the drag finishes.

## Permissions and support

Connect integrations inside their tabs when needed. Menu Bar and automatic pasting may require Accessibility permission. Media and Apple Notes need Automation; browser scripting may need its own JavaScript setting. Calendars and Reminders each request access. Screenshot collection needs access to the screenshot destination.

**Media support:** Music, Spotify, VLC and browser audio/video in Chrome, Safari and Arc have direct integrations. Firefox uses the included browser add-on and a local Native Messaging connection. Choose **Set up Firefox** in Media and load the revealed add-on through Firefox’s developer page; the development add-on must be loaded again after Firefox restarts. Each supported Firefox tab/frame gets its own source and playback controls. VLC exposes fewer metadata fields.

Download totals appear when the browser provides usable metadata. Brightness feedback observes hardware keys, does not know the exact brightness and does not replace the macOS HUD. Privacy indicators are best-effort device/process observations, not a replacement for macOS's own indicators.

Detailed behavior and the script JSON protocol: [integrations](NOTCH_INTEGRATIONS.md), [media and system controls](NOTCH_MEDIA.md), [Shelf, notes and timers](NOTCH_PRODUCTIVITY.md).

## Clipboard controls

Pinned clips and recent ranges load in groups of 20. Use **Show more pinned clips** under pins to see older matches. Expanding all recent ranges loads rows as you scroll. The numbered shortcuts refer to the first nine recent matches. Select All covers all matching pins and recent clips, including unloaded pages. Confirm before deleting a selection or a pinned clip. Clear removes unpinned history. A shortened preview still copies the whole clip. See the [shortcut table](../README.md#shortcuts).

## Clipboard storage

The first launch of the app or either clipboard CLI upgrades the history database in place. Close older clients first. The upgrade keeps clip IDs, pin state and copy counts. Text, previews, RTF, HTML, image payloads, file references and source app fields use authenticated encryption. The full-text index is built in memory on demand. File copies store references to the original files. Moving or deleting those originals affects what you can paste.

The SQLite database still exposes settings, timestamps, clip type, sizes, counts and pin state. Deduplication identifiers and media filenames can reveal repeated items. Existing backups and snapshots may contain older readable copies. The macOS pasteboard, original files and exports are outside this storage protection.

The encryption key lives in the local Keychain. If history is unavailable, unlock the original Keychain, close other clients and restart Auvylet. Preserve the database and its media folders. Losing the original key can make saved content unrecoverable. Older clients cannot write new clips to upgraded history.

The size limit covers combined plain text, RTF and HTML, or the captured image. A zero setting removes the user limit. Decoding still rejects image or RTF input over 128 MiB and images exceeding 40 million pixels or 16,384 pixels on either axis.

## Local verification

Run `make test` and `make dev`. The development bundle opens the notch and lives in `.build/dev/Auvylet.app`. `FLUXBAR_NOTCH_CAPTURE_DIR=/tmp/fluxbar-notch-review make dev` captures every notch tab to local PNGs and exits the development app. Use a packaged, signed bundle to verify Automation and macOS privacy grants. Visual captures cover the current display; physical notch placement, trackpad gestures, file drops into other apps and permission-dependent integrations need interactive hardware verification.

## Rename compatibility

Auvylet is the product name starting with version 2.0. The bundle identifier, internal FluxBar executable, `flux` / `clip` commands, storage paths and battery helper retain their existing identifiers to preserve history, settings, permissions and installed controls. Click the menu bar meter to open Network in the notch.
