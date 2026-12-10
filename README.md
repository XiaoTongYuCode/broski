# Broski

A universal (iPhone · iPad · Mac) persona: a **3D head** (`Head.usdz`, rendered in Metal) on a
**2D body** (an SDF silhouette drawn in the same pass), with the gradient look in light mode and
the blue glow in dark mode.

```sh
bun broski:ios     # newest iPhone Pro simulator   (SIM="iPhone 17" bun broski:ios)
bun broski:ipad    # iPad Pro 13-inch simulator
bun broski:mac     # native Mac app
bun head           # re-sculpt Head.usdz (scripts/make-head.swift → usdzip)
bun asc:create     # register com.joeblau.broski + App Store Connect record (joeblaudev, team K78G42H4U2)
```

## Layout

- `Packages/BroskiPersona`: the reusable persona. Drop `PersonaView(engine:)` into any SwiftUI app.
  - `Resources/Head.usdz`: the head mesh (Quick Look shows the baked light gradient)
  - `Shaders.metal`: head gradient, soft silhouette, SDF eyes (blink/wink/smile/squint/glow), 2D body
  - `PersonaEngine`: springs, idle life (breathing, blinks, saccades, wander), attention, gesture clips
  - `PersonaGesture`: blink, double blink, wink L/R, smile, tilt, nod, shake, look around,
    surprised, squint, think, listen, sleep/wake
  - `FaceAttention`: opt-in front-camera face tracking (Vision, on-device) for eye contact
- `App/`: the Broski app: gesture bar, tuning inspector (Rive-style inputs + joystick), Mac menu.

## Interaction

- Pointer hover (Mac, iPad trackpad) or finger drag: Broski follows you; eyes lead, head follows, body trails.
- Tap the head: a playful reaction. Tap elsewhere: Broski looks there. Double-tap: wink. Long-press: listen.
- The eye button toggles eye contact and hand gestures together. Slider button: live rig tuning.
- Mac: every gesture is in the **Broski** menu with a single-key shortcut (B, D, Q, W, S, T, N, H, L, O, X, K, E, Z).
- Debug: launch with `-BroskiGesture smile` to play a gesture on start.

## Camera hand gestures

Open a website or file, then turn on the eye button in the toolbar.
Allow camera access if prompted. Hold one hand where the camera can see the
wrist and fingertips. The status above Broski confirms detection.

- Flick or sweep left for the next window, right for the previous one.
- Keep your palm still and spread your thumb and index finger to enlarge the
  selected window. A wide spread fills the Broski stage.
- Pinch inward to return from full size to the normal arrangement. Lower your
  hand briefly and pinch again to shrink below normal size.
- Lower your hand between gestures to reset the starting finger spacing.

The camera starts off. Eye contact and hand gestures share a local Vision session.
Hand detection runs only with content windows open, processes one hand at up to
16 frames per second, and stores no frames.
Camera capture pauses when the scene is inactive. The trackpad, bottom controls
and keyboard shortcuts remain available with the camera off.

## Tool calls

On Mac, press **1** for a short call, **3** for three concurrent calls, or **9** for nine calls. Repeat to fill both sides and preview stacking.
Calls use separate positions until space runs out. Older icons recede behind newer ones
and return as the front icons leave. The Tools controls
toggle the neutral glass background (on by default) and set the minimum stay after landing (default 1 second).
Select a tool to set its icon color or import a custom SVG for the current session. Imported images
start in their original colors. Choose a color to tint the silhouette, or restore the original from the menu.
The demos simulate completion. Connect a real operation on the main actor with:

```swift
let id = engine.beginTool("Search", icon: Image(systemName: "magnifyingglass"))
defer { engine.endTool(id) }
try await search()
```

Pass an asset image such as `Image("SearchLogo")` for a custom icon. Each call has its own ID,
including concurrent calls to the same tool.

Landed icons drift gently at independent speeds. Drift narrows near neighbours and pauses
with Reduce Motion enabled. During bursts, each stack draws its three foremost layers. Deeper calls retain independent
completion handles and reappear as space opens. Up to 24 badges use live glass, with priority
given to the front layer. Additional badges use a translucent neutral fill. Above 16 visible
badges only front layers drift and the renderer requests 60 Hz. Above 48 badges the live glass budget drops to 12. Debug builds accept `-BroskiGesture stress` to start
1,000 calls, finish them together and log main-actor scheduling intervals to stderr.

## Content windows

The toolbar's stacked-window menu opens files, websites and a three-window **Mercy references**
demo with [Dimension's production notes](https://dimensionstudio.co/work/mercy/) and
[the editors' interview](https://www.rogerebert.com/interviews/mercy-editors-interview).
On Mac, use **⌘O** for files, **⌘L** for a website and **⌥⌘4** for the demo.

Choose **新建展示…** in that menu to paste content, select a type and optionally name the window.
**填入示例** fills an empty input. **体验多窗口 · 上海** opens five examples including live weather.
Use the file picker for automatic format detection and multi-file selection.

| Content | What you can do |
| --- | --- |
| Source, logs, text | Read highlighted code with line numbers, wrap lines and copy originals. Large or unknown sources fall back to plain text. |
| Markdown | Read tables, links, highlighted fences, dollar-delimited KaTeX formulas and Mermaid fences. |
| HTML, SVG | Preview standalone markup. HTML scripts are off by default. Enable only for trusted input. External assets and sibling files are restricted. Use the website viewer for hosted pages. |
| JSON, JSONL, Notebook | Expand a tree or read notebook cell sources without executing them. |
| CSV, TSV, PSV | Filter, sort, page and plot a numeric column. The first row supplies labels. Limits are 10,000 data rows and 200 columns. |
| Mermaid, LaTeX | Render a diagram or a KaTeX-compatible formula. Full TeX documents are outside this viewer. |
| Maps and tracks | Search a place or enter latitude, longitude. View GeoJSON points and outlines, basic GPX tracks and KML coordinates. GeoJSON uses longitude first. |
| Weather | View current conditions and seven local forecast days. Refresh with the arrow. |
| Utilities | World clocks by time zone, a visual countdown in minutes, a date picker, hex swatches and local QR generation. |
| Calendar and contacts | Read common ICS and vCard fields without importing them. |

Text file previews accept UTF-8 and BOM-marked UTF-16 up to 4 MiB. Renderers and their notices
ship in the package's Resources/Preview directory. No CDN is needed for document rendering.
MapKit loads maps and searches places. Unresolved place names may be sent to
[Open-Meteo geocoding](https://open-meteo.com/en/docs/geocoding-api).
Weather sends the selected coordinates to [Open-Meteo](https://open-meteo.com/en/docs).
Neither feature requests device location. The Shanghai example uses fixed coordinates.

A single preview can sit left, below or right. Open more files to arrange them around
the face, with smaller previews behind the front pair. Select a neighbour, swipe horizontally on the bottom window counter,
or use **⌘[** and **⌘]** to cycle. Scroll inside the selected document or website.
Only browsers have an address bar. Images, movies and PDFs use their oriented image, video
or first-page dimensions. Text uses an estimated reading area and Word uses a paper proportion.

Pinch or use the magnifiers to resize. The diagonal arrows fill the character area and
restore the arrangement. **⌘0** also restores the selected window. On Mac, horizontal trackpad scrolling switches windows only when started over the bottom
controls. Web pages keep their own scrolling and stay steady while reading. Wide pages
automatically fit down to 45% scale, with scrolling available beyond that limit.
While reading, idle character rendering runs at 30 fps and speeds up for interactions.
Reduce Motion disables floating and simplifies arrivals.

Tool hosts can present results directly on the main actor. Each result has a stable handle
independent of the temporary icon shown by `beginTool`.

```swift
let windows = engine.windows
windows.placement = .below
let document = windows.openFile(userSelectedURL)
let notes = windows.openMarkdown(summary, title: "Notes")
windows.openCode("print(42)", language: "swift")
windows.openHTML("<h1>Welcome</h1>")
windows.openMap("Shanghai")
windows.openWeather("31.2304,121.4737")
windows.openContent(.table, value: "Day,Count\nMon,3\nTue,5")
if let browser = windows.openWeb(sourceURL) {
    windows.navigate(browser, to: nextURL)
    // A mounted browser exposes its WebKit WebPage through windows.webPage(for:).
}
windows.select(document)
windows.setZoom(1.5)
windows.move(by: 1)
windows.close(notes)
```

Images use a bounded preview. Audio and video pause when another window takes focus. PDF, Word and other supported files
use system Quick Look. At most four neighbouring previews remain mounted. Returning to a
distant web window reloads its last URL, so page history and unsubmitted form edits can be lost.
An external gesture recognizer can call the same selection and zoom methods.
