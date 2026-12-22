# Dock click

Clicking Hotbar's Dock icon opens the shelf above that icon, or beside it for a side Dock, with Settings › Placement on Dock icon and Alignment Center (the defaults, and the fixture's); Left or Right offsets it from the icon, and Screen center or Free ignore the icon ([Settings](./settings.md)). Hotbar becomes active, as any Dock click makes it. A second click, or Esc once no popover, search or filter is open, closes it and hands focus back to the app that was in front before Hotbar became active, when that app has a window on the current Space; otherwise Hotbar hides and macOS picks. Nothing is handed back while another Hotbar window, such as Locate…'s open panel, Settings, Feedback or onboarding, is open. The Show shelf shortcut (⌃⌥⌘H in the fixture; a first run has none until onboarding records one), or the shown page's own shortcut, also closes a Dock-opened shelf (`same_trigger`) and hands focus back as Esc does, and no case covers it. With the missing-app popover open, Esc closes only the popover, while a Dock click closes both ([Filling pages](./filling.md)). A Dock open shows the page committed last. A Dock click while it's open closes it and keeps it closed: the mouse-up closes it as an outside click in the Dock band, and the reopen that follows within 500 ms is swallowed. Focus goes back as the button goes down, before the Dock activates the clicked app, so a click on another app's icon leaves that app in front. Only a left press arms the swallow. A Click Hotbar shelf ignores outside clicks, and so does one with apps being added, so there the Dock's reopen closes it as `same_trigger` with nothing swallowed ([Closes on](./closes-on.md)).

## Sub-features

- `A5` opens centred on the clicked icon, above the Dock.
- `A6` closes on a second Dock click, stays closed, and hands focus back.
- `A7` closes on Esc after a Dock click and returns focus.
- `A10` hands focus back to the app that was in front before the Dock click, not to Finder, after Esc and after a second Dock click.
- `B1` swallows a Dock click while open: the shelf closes and stays closed.
- `B2` doesn't swallow after an outside click away from the Dock band, even within 500 ms.
- `B3` keeps magnified Dock icons under the shelf.
- `B4` sits above an auto-hidden Dock, and after the Dock hides the shortcut reuses that point.
- `B5` and `B6` open beside a left or right Dock at the click height, and the shortcut reuses that point.
- `B7` closes on a middle-button press in the Dock band, and the next Dock click still opens: only a left press arms the swallow (M5).
- `A12` closes a Dock-opened shelf on a click on another app's Dock icon, and that app comes to the front and stays there.

## How to get to it (user POV)

- Click the Hotbar icon in the Dock, revealing it first if it auto-hides.

## Driving it with hotbar-drive

Preconditions:

- Baseline, and the target's Dock item exists: `doctor`'s `target.dock_item` is not null. Doctor still returns ok when it is null.

- **Open from the Dock.** Run `.agents/skills/verify-hotbar/scripts/hd click-dock` (`run A5`). It reads the item frame from the Dock's AX tree by URL. An auto-hidden Dock is revealed by moving the pointer to the screen edge and posting eight 4 pt pushes against it, then waiting up to 3 s for the AX list frame to come on screen. A Dock that doesn't reveal blocks the case. The pointer then follows the icon while magnification moves it, and a real mouse-down and mouse-up land on it. The log gains `show` with `trigger: dock`. The shelf's midX equals the click x (unless clamped at a screen edge), its bottom sits above the revealed Dock's top, and `lsappinfo` shows the app in front.
- **Close from the Dock.** Click again (`run A6`). The log gains `hide` and no `show` follows within 1 s, and TextEdit is in front again.
- **Esc after a Dock click.** Run `run A7`. The log gains `hide` with reason `esc`, TextEdit is in front, and `def` lands in TextEdit.
- **Hand back past Finder.** Run `run A10`, with **Click wallpaper to reveal desktop** off for the case. Each of three rounds clicks bare desktop (Finder in front), clicks TextEdit's window (TextEdit in front) and clicks the Dock icon (`show` with `dock`, Hotbar in front). Esc logs `hide` with reason `esc` and `hand_back` with `app` `com.apple.TextEdit`. `lsappinfo` shows TextEdit in front, AX keyboard focus is in TextEdit, and no `app_activated` names `com.apple.finder` for 0.6 s after the Esc. The round then opens from the Dock again and clicks the Dock icon to close: `hide` with `outside_click`, `trigger` with reason `swallowed`, and the same four checks.
- **Swallow.** Open with the shortcut, then click the Dock icon (`run B1`). The real app logs `hide` with `outside_click`, then `trigger` `dock` with reason `swallowed`; the stand-in logs `same_trigger`. The case checks only that a `hide` arrives and no `show` follows within 1 s.
- **No swallow away from the band.** With auto-hide and **Click wallpaper to reveal desktop** off, open with the shortcut, click bare desktop, and click the Dock icon at once (`run B2`). The runner finds the Dock icon before the desktop click and reaches it with one pointer move, so the two mouse-ups land about 200 ms apart (a `harness:` note in the case). `hide` with `outside_click` comes first, then `trigger` `dock` less than 500 ms after it by `t_ns`, then `show` with `dock`.
- **Magnification.** With magnification on, open from the Dock and sweep the pointer along it (`run B3`). At each of 15 points, CGWindowList orders the shelf in front of every Dock window it overlaps.
- **Auto-hide.** Run `run B4`. The Dock-click frame sits above the revealed Dock. After the pointer leaves, the AX list frame goes off screen, and a shortcut press logs the same frame.
- **Side Docks.** Run `run B5` (left) and `run B6` (right). The runner sets the orientation through CoreDock. The shelf sits beside the Dock list, centred on the click y, and the shortcut logs the same frame. The next case's baseline, or cleanup, puts the Dock back.

- **Another button in the band.** Run `run B7` (auto-hide and Click wallpaper to reveal desktop off). It opens with the shortcut, presses the middle button on bare desktop or the Dock's own background 60 pt past the end of the icon row, or in the middle of the gap between the row's end and the display's edge when the row nearly fills the display (`dock-band-point` in `steps.jsonl`), and expects `hide` `outside_click`. Then a real Dock click must log no `trigger` with reason `swallowed` and a `show` with trigger `dock`. Before the M5 fix the middle press armed a wait for the next left mouse-up, the Dock click's own mouse-up started the swallow window, and its reopen was swallowed.
- **Another app's icon.** Run `run A12`. With Calculator running, each of three rounds clicks TextEdit, opens from the Dock and clicks Calculator's Dock icon: `hide` `outside_click`, and Calculator in front, still there 0.8 s later.

## Gotchas

- On the 1024 pt runner display (run 48408407899) the icon row ran from x 31 to 993, so both points 60 pt past its ends were off screen and B7 reported blocked. The gap's middle, about 15 pt in from the edge, is still inside the app's Dock band, which spans the display's full width.
- B7 presses the middle button, not the right one. A right-click on bare desktop opens Finder's menu and one on the Dock opens the Dock's menu. Neither may take Esc under the run's rules, and a Dock click while either menu is open only closes the menu. Both buttons took the same path in the app before the fix.
- With magnification on, icons move under the pointer. `click-dock` re-reads the item frame up to six times, until it moves less than 3 pt, before it clicks.
- B2 turns auto-hide off for the case, because revealing a hidden Dock takes longer than the 500 ms window. On a Mac with no bare desktop on any display, B2 is blocked.
- B2 also turns off **Click wallpaper to reveal desktop** (WindowManager's `EnableStandardClickToShowDesktop`, restored from the snapshot). With it on, the desktop click starts the reveal, and on the CI runner the Dock dropped a click made during the reveal in 3 of 6 tries: no `trigger` line at all. With it off, 4 of 4 tries reopened. A dropped click there is macOS, not Hotbar's swallow.
- On the CI runner each posted event takes about 50 ms, so a 150 ms glide takes about 740 ms (`glide_ms` on each `click` step). Cases that time two clicks against each other post as few events as possible between them.
- Clicking bare desktop with "Click wallpaper to reveal desktop" on can move windows aside. The next baseline brings TextEdit back to the front.
- B3 proves stacking, not pixels. On the CI runner `--screenshots` adds one capture after the show; the 15-point sweep itself takes none.
- On macOS 27 the revealed floating Dock is taller than the old auto-hide band `max(tileSize, 48) + 16`. With tile size 66 it measured 93 pt on the built-in display and 96 pt on the external, so A5, B4 and G2 failed by 3 to 6 pt (`RESULTS_E2E.md` in the S2 spike). Since 5cad6d2, `Placement` estimates the band as tile size + 30 pt. B4 passes on the CI runner (run 48134238297). G2 needs two displays.
- With two displays, a left or right Dock lives on the outer display, so B5 and B6 may run on the external one.
- A notice strip grows the shelf 56 pt upward. On a side Dock the header and grid, not the frame, stay centred on the click y, so B5 and B6, which read the frame, would fail on a library that loads with a notice. The fixture loads without one, and no case opens from the Dock under a notice.
- Closing a Dock-opened shelf used to hand focus back through `NSApp.hide` alone, which lets macOS pick the app that comes forward. In CI run 48179084567 it picked Finder instead of TextEdit for every close of a shelf Hotbar was active for (A5 to A7, B3 to B6, C4, F2), with the same app build that handed back to TextEdit in runs 48172250312 and 48175797969. The app log showed `app_activated` with `com.apple.finder` about 45 ms after `hide`. Hotbar now remembers the app in front before it became active and activates that app on close. A10 sets up the same history (Finder, then TextEdit, then the Dock click) on purpose.
- Read the `hand_back` line after a close. With `app` set, Hotbar activated that app, and an `app_activated` line for it should follow. With `reason` `hide`, Hotbar fell back to `NSApp.hide` because there was no previous app, it quit, it has no window on the current Space (E1 and E2), or activating it failed, so macOS chose the app, and Finder can come forward again. No `hand_back` at all means Hotbar wasn't active, or another Hotbar window such as Locate…'s open panel was open, and nothing was handed back. A Dock-click close logs `hand_back` as the button goes down, before the `hide`, and again after the swallowed `trigger` when Hotbar is active again as the Dock's reopen lands (A10 in run 48336257635). A10 checks the first. An `app_activated` for `com.apple.finder` after a `hand_back` that names TextEdit means something else took focus after Hotbar handed it back.
