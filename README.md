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
- Eye button: camera eye contact. Slider button: live rig tuning.
- Mac: every gesture is in the **Broski** menu with a single-key shortcut (B, D, Q, W, S, T, N, H, L, O, X, K, E, Z).
- Debug: launch with `-BroskiGesture smile` to play a gesture on start.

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
if let browser = windows.openWeb(sourceURL) {
    windows.navigate(browser, to: nextURL)
    // A mounted browser exposes its WebKit WebPage through windows.webPage(for:).
}
windows.select(document)
windows.setZoom(1.5)
windows.move(by: 1)
windows.close(notes)
```

Images use a bounded preview. Video pauses when another window takes focus. UTF-8 Markdown
supports headings, simple lists and inline formatting. PDF, Word and other supported files
use system Quick Look. At most four neighbouring previews remain mounted. Returning to a
distant web window reloads its last URL, so page history and unsubmitted form edits can be lost.
An external gesture recognizer can call the same selection and zoom methods.
