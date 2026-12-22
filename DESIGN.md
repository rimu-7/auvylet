# Auvylet presentation system

Auvylet is an operation-focused native macOS utility. The notch owns overview, clipboard and instant module actions. The app window hosts advanced configuration. The network meter is the only Auvylet menu bar item. UI refinements reuse the existing observable models and service actions. Storage, CLI commands, monitoring, launch-at-login and update installation remain outside this layer.

## Notch workspace

The compact notch stays black and reserves the actual camera width for the housing. The top-center fallback supports other displays. The expanded workspace measures up to 840 × 555 points, with rounded lower corners and shoulders that meet the screen edge. Home, Clipboard, Network, Shelf, Timer and Battery share a labeled navigation strip. More exposes Note, Favorites, Agenda, Progress, Keep Awake and Menu Bar. The gear opens Settings.

Hover opens after 120 ms. Leaving closes the panel after 350 ms unless it is pinned, dragging files or presenting a modal. Escape dismisses the current interaction or closes the panel. The global shortcut opens Clipboard with keyboard focus. Expansion takes 220 ms and collapse takes 180 ms. Reduce Motion skips both animations. Closing removes the expanded SwiftUI subtree and releases clipboard/thumbnail caches. Native nonactivating NSPanel presentation preserves the user's previous app as the paste target.

Notch content uses white primary text, muted white secondary text and restrained mint/cyan/orange status accents over black and near-black surfaces. Use brighter mint and cyan for clipboard type badges on dark surfaces.

## Navigation

Settings → Advanced settings opens Control Center. The persistent sidebar contains Overview, ClipBar, Battery, Caffeine, Network, Modules and Appearance. Module pages remain accessible with the network meter hidden. Overview cards open the corresponding page. Minimum window size is 960 × 680 points, with a default content size of 1180 × 820 points. The Dock preference applies while this window is open.

## Materials

`WorkspaceGlass.swift` defines the common backdrop and the Background blur control. The notch uses a dark tint and the Control Center follows the system appearance. `NSVisualEffectView` blends the desktop behind the window. The 0–100% preference changes its contribution and the tint together in 5% steps. The default is 75%. At zero the desktop material is removed. Text and icons stay outside the blur layer. Reduce Transparency and Increase Contrast make the backdrop opaque while preserving the stored preference. The compact notch remains black.

`NotchSurface` adds a subtle edge and fill above this backdrop. Use the heavier `FluxGlass` treatment for interactive groups such as navigation. Controls support native glass on macOS 26 with a compatible SDK and a thin material fallback on older systems. Keep the selection indicator distinct from hover and keyboard focus.

## Semantic palette

| Purpose | Token | Base color |
| --- | --- | --- |
| Focus / system | crystal | #3B82F6 |
| Network | network | #0EA5E9 |
| Healthy battery / charge hold | battery | #10B981 |
| Caffeine | caffeine | #F97316 |
| Clipboard / text | clipboard | #6366F1 |
| Code | code | #14B8A6 |
| Images | image | #8B5CF6 |
| Active charging / files | amber | #F59E0B |
| Color clips | rose | #F43F5E |
| Destructive action | system red | Adaptive system red |

Use semantic accents in icon badges, chart lines, selected controls and status indicators. Foreground body text stays adaptive and high contrast. Do not spread full-strength gradients across reading surfaces. Clip colors are actual captured swatches; charts contain actual view-lifetime telemetry rather than illustrative history.

## Type and spacing

System rounded semibold titles and metrics pair with standard system body text. Page titles are 25 points, panel titles 14 points, body 12–13 points, metadata 9–11 points. Monospace is reserved for code, paths and measurements. All changing figures use tabular digits; supported systems use numeric content transitions. Panels use 16–20 points of inset, page gutters 24–26 points, and 14–18 point gaps. Interactive glass controls use 10–20 point radii, separate from information-panel radii.

## Clipboard

One workspace serves the notch and Control Center. Keep search, type and size filters above pinned clips and recent ranges. Both lists load summaries in groups of 20. Use the query count for the pinned heading. Recent ranges load as they become visible and refresh against the latest query revision. Numbered shortcuts match the first nine recent results. Selection spans both lists. Destructive batch actions freeze the selected IDs before confirmation.

Inline previews decode on a worker. Limit image previews to 900 pixels and displayed text to 50,000 characters. Copy retrieves the full payload. Clipboard keyboard routing uses a weak window reference and leaves editing commands to the field editor.

## Resource behavior

The advanced window detaches its hosting controller when closed, minimized or fully occluded. The clipboard model releases cached results when the last workspace closes. UI charts use bounded histories. Verify idle memory and scrolling performance separately on target hardware.

## Responsive geometry

Keep the camera strip clear. At narrow widths the navigation strip keeps the active label and scrolls horizontally. Control Center uses a centered detail canvas with a maximum width of 1180 points. Overview, network and battery grids use equal cell widths and a shared row height.
