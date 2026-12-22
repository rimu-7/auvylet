# Firefox & Zen Browser Setup

Auvylet automatically registers its local native messaging host (`com.auvylet.media`) on launch.

## Load the Extension

1. Download `auvylet-firefox-extension.zip` (or `.xpi`) from [Releases](https://github.com/rimu-7/auvylet/releases) and unzip it, or use `Resources/BrowserMedia/firefox/` from a source checkout.
2. Open [`about:debugging#/runtime/this-firefox`](about:debugging#/runtime/this-firefox) in Firefox or Zen.

   <img src="1.jpeg" width="680" alt="Open about:debugging#/runtime/this-firefox in Firefox">

3. Click **Load Temporary Add-on...**.

   <img src="2.jpeg" width="680" alt="Click Load Temporary Add-on">

4. Select `manifest.json` from the extension folder and click **Open**.

   <img src="3.jpeg" width="680" alt="Select manifest.json and click Open">

5. Play any video or audio (YouTube, Spotify Web, SoundCloud, etc.) — Auvylet will display the title, thumbnail, seek bar, and controls in the notch.

## Why Temporary Add-ons Disappear on Restart

Firefox automatically removes unsigned extensions loaded via `about:debugging` whenever you close the browser. To keep the extension installed permanently:

- **Recommended (works in standard Firefox Release):** Submit `dist/auvylet-firefox-extension.zip` to [Firefox Add-ons (AMO)](https://addons.mozilla.org/developers/) as **Listed** (public store) or **Unlisted** (self-distributed signed `.xpi`). Install the signed `.xpi` once and it survives restarts.
- **Local dev option (Firefox Developer Edition / Nightly / Zen only):** Open `about:config`, set `xpinstall.signatures.required` to `false`, and install the packaged `.xpi` via `about:addons`.

## Publishing to Firefox Add-ons (AMO)

- Extension source lives in `Resources/BrowserMedia/firefox/`.
- Verify `browser_specific_settings.gecko.id` (`auvylet-media@auvylet.local`) — change it only if required by your AMO account.
- Run `bash scripts/package-extensions.sh` to build `dist/auvylet-firefox-extension.zip` and `dist/auvylet-firefox-extension.xpi` with `.sha256` checksums.
- Upload `dist/auvylet-firefox-extension.zip` in the [AMO Developer Hub](https://addons.mozilla.org/developers/).
