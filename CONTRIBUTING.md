# Contributing to Auvylet

Thanks for helping out! Bug reports, ideas, docs fixes and code are all welcome.
New to the project? Look for issues labeled **good first issue**.

## Reporting bugs and ideas

Open an [issue](https://github.com/rimu-7/auvylet/issues/new/choose) and pick a template.
For battery problems, include the setup/status message shown near the top of the Battery tab.

Found a security problem (for example in the root battery helper)? Please don't open a public issue.
Use GitHub's [private vulnerability reporting](https://github.com/rimu-7/auvylet/security/advisories/new) instead.

## Setting up

The app targets macOS 13+. CI runs tests and universal packaging in parallel on macOS 15 Intel with Xcode 26.3. Select **Run the Swift suite on Apple Silicon** when starting CI manually for additional native coverage. Packaging always checks both architectures. Run the Swift Testing suite with Swift 6+ (Xcode 16+ or current Command Line Tools); the bundled test runtime may require macOS 14 or newer.

```bash
git clone https://github.com/rimu-7/auvylet.git
cd auvylet
make build    # debug build
make test     # run the discovered Swift Testing suite
make dev      # launch a local signed debug .app with Control Center
make run      # start the menu bar app from the terminal (Ctrl+C to quit)
make preview  # start the app and open its popover immediately
```

The Make targets work around stale SwiftPM private interfaces and automatically
select an older installed SDK when Command Line Tools is missing the SwiftUI
`StateMacro` plugin required by its default SDK. An explicit `SDKROOT` takes
precedence, for example:

```bash
SDKROOT="$(xcrun --sdk macosx26 --show-sdk-path)" make run
```

To try a change exactly as users get it:

```bash
make install  # builds and opens the DMG; drag Auvylet into Applications in Finder
```

## Where things live

| Folder | What it does |
| :-- | :-- |
| `Sources/Auvylet` | The menu bar app: status items (AppKit) and the popover (SwiftUI) |
| `Sources/AuvyletCLI`, `Sources/clip` | Command line tools |
| `Sources/ClipCore` | Clipboard database (SQLite via GRDB, FTS5 search) and the pasteboard watcher |
| `Sources/NetCore` | Network sampling and data usage |
| `Sources/PowerCore` | Battery readings, SMC access, charge limit logic, macOS charge limit bridge |
| `Sources/PowerDaemon` | `com.fluxbar.powerd`, the root helper that enforces the charge limit |
| `scripts/` | App build, installer, icon generator |

## Guidelines

- **Keep it light.** Auvylet runs all day. Avoid timers and polling where an event or notification exists,
  and stop work when nothing is on screen. Mention the impact in your PR if you touch anything that runs in the background.
- **Keep it native.** Prefer AppKit/SwiftUI and system frameworks over new dependencies.
- **Privacy.** The only network request is the daily update check to GitHub Releases (`Sources/ClipCore/Update`). Please keep it that way: no analytics, no telemetry.
- **Battery helper changes need extra care.** It runs as root. Keep it small, validate all input,
  and make sure it always restores normal charging when stopped or removed.
- **Add a test** for logic changes in `ClipCore`, `NetCore` or `PowerCore` (see `Tests/`).
- Match the surrounding code style. Small, focused PRs are easier to review than big ones.

## Pull requests

1. Fork the repo and create a branch from `main`.
2. Make your change, with tests where it makes sense.
3. Run `make test`.
4. Open a PR describing what changed and how you tested it.

CI builds and tests every PR.

## Releasing (maintainers)

1. Update `Sources/ClipCore/AuvyletInfo.swift`, the two browser manifests under `Resources/BrowserMedia` and the Chromium setup copy. Use the numeric version in the manifests. Start `docs/releases/v<VERSION>.md` with `# Auvylet <VERSION>`.
2. Run `bash scripts/check-release.sh v<VERSION>`, `make test`, `make test-browser` and `python3 Tests/ReleaseScripts/test_release_scripts.py -v`. With a full Xcode installation, run the packaging checks below.
3. Push the release commit to main and wait for CI and the browser workflow. CI checks the packaged clipboard migration on a fresh GitHub-hosted Mac. Keep real user accounts out of this test.
4. Tag that exact commit with `v<VERSION>` and push the tag. Only a tag push publishes. Manual Release runs produce downloadable artifacts for review.
5. Verify the public release and its download checksums. A prerelease tag such as `v2.1.0-beta.1` leaves Latest unchanged. Rerunning a failed upload resumes the draft. Published releases are preserved.

```bash
UNIVERSAL=1 bash scripts/build-app.sh
bash scripts/package-extensions.sh
UNIVERSAL=1 bash scripts/verify-release.sh
python3 scripts/verify-assets.py dist
```

The build job has read-only repository permissions. A separate publish job uploads the four Mac archives and three browser packages with their seven checksums to a draft. It compares the exact filenames and SHA-256 digests on GitHub before publication. Keep the legacy FluxBar names and bundle roots for older clients. The keyless Chromium store ZIP stays in Actions artifacts for store submission.

The packaging jobs mount the DMG read-only, copy the app into a directory with spaces,
verify its signature and bundled resources, and launch its non-invasive installation check.
This check never installs a helper or changes login items.

To distribute a notarized DMG that opens under normal Gatekeeper settings, configure
`MACOS_CERT_P12`, `MACOS_CERT_PASSWORD`, `SIGN_IDENTITY`, `APPLE_ID`, `APPLE_TEAM_ID`
and `APPLE_APP_PASSWORD` in the release repository's secrets. Without them the workflow
builds an ad-hoc-signed DMG, which requires the graphical **Open Anyway** approval.
The ZIP remains an update payload; the DMG is the primary end-user installer.

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).
