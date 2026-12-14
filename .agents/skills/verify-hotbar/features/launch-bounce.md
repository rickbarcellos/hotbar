# Launch bounce

A click that launches an app that isn't running bounces its icon like the Dock (DESIGN.md, Motion): about 18 pt, 700 ms a hop (350 ms up with a quadratic ease-out, 350 ms down with a quadratic ease-in), up to three hops, stopping when the app finishes launching. A stop finishes the hop in flight and lands at rest, never mid-air. It plays on the shelf's page and in search results, and the clicked icon's name label hides on the click and stays hidden until the pointer leaves the icon. There's no bounce for Return or a number key, with Reduce Motion on, for an app that's already running (the click only activates it), or in Click away, which closes the shelf on launch. Core Animation runs it (`transform.translation.y` on the icon's layer, key `bounce.launch`); the launched process's `isFinishedLaunching` or `isTerminated` ends it, and hiding the shelf puts every icon back at rest.

## Sub-features

- `Q1` Pointer leaves: a click on Calculator (not running) logs `launch`, `label_hidden`, `bounce` `start` and `bounce_end` `launched` at a hop boundary after Calculator finished launching; captures show the icon about 18 pt up, then back at rest; no label returns while the pointer rests; a second click on the running app doesn't bounce. Click Hotbar: a fresh launch starts a bounce, and closing the shelf mid-hop stops it.
- `Q2` Pointer leaves: Return on the not-running Chess result opens it with no bounce; a click on the not-running Dictionary result bounces it in the results the same way.
- `Q3` Click away: a click on Calculator closes the shelf on launch with no bounce; with the system's Reduce Motion on, Pointer leaves doesn't bounce either.

## How to get to it (user POV)

- Settings › General › Closes on › Pointer leaves (or Click Hotbar), open the shelf and click an app that isn't running. Search, then click a result the same way.

## Driving it with hotbar-drive

Preconditions:

- Each case relaunches on the fixture's three pages as a schema 2 file with `stayOpen` set (`whilePointerInside`, `untilClicked` or `standard`). GitHub's macOS image has Reduce Motion on, so Q1, Q2 and Q3's Click away half relaunch the Debug build with `HOTBAR_IGNORE_REDUCE_MOTION=1`, which only the bounce reads; Q3's second half relaunches without it. The apps the cases click mustn't be running (each case checks), and `launching` quits what they started.

- **Shelf.** `.agents/skills/verify-hotbar/scripts/hd run Q1` captures Calculator's tile at rest, rests the pointer on it until `label`, clicks it, and expects `launch` (click), `label_hidden` and `bounce` `start` (index 3). It polls `isFinishedLaunching` every 10 ms. `bounce_end` must say `launched`, come `index` × 0.7 s (±0.08 s) after the start, and no earlier than the launch finished and within one hop after it. The highest frame must show the icon 10 to 19 pt up, none down, and a capture after `bounce_end` must show it at rest. No `label` for Calculator follows for 1 s, and no `hide`. A second click logs `launch` and no `bounce` within 1 s.
- **Results.** `run Q2` types `chess` and presses Return: `launch` reason `return`, no `bounce`. It reopens, types `dictionary`, confirms Dictionary in AX and clicks the first tile 80 pt in and 137 pt down from the shelf's top left. The AX group reports its child's frame in the wrong coordinates. The case checks the same bounce and that no label from the underlying page appears. At the 18 pt peak, at least 2 pt must separate the icon and section title.
- **Frames.** Q1 and Q2 start a cropped ScreenCaptureKit stream before mouse-down, only with the existing capture grant. `bounce-burst` in `steps.jsonl` records each displayed frame between `bounce` and `bounce_end` on the state log's clock. Measure the icon against a stationary neighbor in Q1 or the section title in Q2, not the desktop: the shelf can move when the Dock resizes. Compare `screens/Q1_shelf_peak.png` and `screens/Q2_results_peak.png` with the matching `_rest` and `_landed_rest` captures. The 20 pt gap between the title and icon boxes at rest shrinks to 2 pt. Visible marks can sit further apart because of transparent icon padding.
- **None.** `run Q3`: in Click away a click logs `launch`, `hide` reason `launch` and no `bounce`; then, only when Reduce Motion is on, Pointer leaves without the override logs `launch` and no `bounce`, and the shelf stays.

## Gotchas

- `bounce` reason `launched` is when the app saw the launch finish (the hop then finishes); `bounce_end` is the landing. `bounce_end` reason `capped` means three hops passed first, `hidden` that the shelf closed mid-bounce, `failed` that `openApplication` returned an error.
- `openApplication` can complete before `isFinishedLaunching`. A bounce that ends at 0.7 s for an app that takes longer to launch stopped on the wrong signal.
- The bounce bench (`HOTBAR_BOUNCE_BENCH`, `Tools/Bench/analyze_bounces.py`) measures frame cadence, commits, the curve and landings without launching anything; e2e.yml runs it with `bench` on, and `Tools/Bench/bounce_bench.sh` runs it on a Mac.
- With `Q2` explicitly listed and `bench` on, the same workflow runs six matched pairs of open benchmarks instead of two. Main goes first in odd pairs and the candidate in even pairs. Compare the two orders separately to check for drift.
