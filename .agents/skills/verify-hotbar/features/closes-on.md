# Closes on

Settings › General › Closes on (the first row of the Opacity group, which replaced Pin open; Paper 20n) picks when the shelf goes: Click away, Pointer leaves or Click Hotbar. Click away is the default and the recommended one, and behaves as the shelf always did: an outside click, a launch or Esc closes it. Pointer leaves (20o) closes it once the pointer has been on the shelf and then left, after the same wait as the Dock's auto-hide (`com.apple.dock` `autohide-delay` plus `autohide-time-modifier`, 0.2 s and 0.5 s when unset, so 0.7 s by default, kept within 0.1 to 5 s, read at every open). A shelf opened with the shortcut stays put until the pointer reaches it. It stays through a launch, so several apps can open from one visit; an outside click and Esc still close it, the close has no motion, and it never closes while one of its menus, an icon drag, the missing-app popover or an open panel is up (the wait starts again when that ends). It logs `hide` reason `pointer_left`. Click Hotbar (the old Pin open, 20k–20m) keeps the shelf open: it floats above other windows (window level floating), takes keys only when it opens or a control in it needs them, and stays open through a click outside and a launch. The launched app comes to the front under it. Esc closes it while it has focus, and any trigger while it shows closes it at any time (`hide` `same_trigger`): the shortcut, Hotbar's Dock icon, a Finder, Spotlight or `open -a` reopen, or the shown page's own shortcut; another page's shortcut switches page. With any choice the gear still closes it as Settings opens, and the ask card's Send feedback as Feedback opens (`hide` `feedback`). The choice saves to the library at once as `settings.stayOpen` (`standard`, `whilePointerInside`, `untilClicked`) with `settings.pinned` (true only for Click Hotbar) kept for older builds, which a file with only `pinned` migrates from, and logs `setting_changed` `stay_open=<value>`. Onboarding's Placement step asks the same question.

## Sub-features

- `N1` picks Click Hotbar in Settings, then checks the shelf floats, Esc closes it while key, an outside click and a launch leave it open, and the shortcut closes it (Paper 20k, 20l, 20m, 20n).
- `N2` picks Pointer leaves, then checks a shortcut open waits for the pointer, a launch with the pointer on the shelf leaves it open, and leaving closes it after the Dock's wait (20o).

## How to get to it (user POV)

- Open Settings from the shelf's gear or ⌘, and pick General › Closes on.

## Driving it with hotbar-drive

Preconditions:

- Baseline, with Calculator on the fixture's page 1. N1 and N2 relaunch on their own copy of the fixture (`libraries/N1/`, `libraries/N2/`), and the fixture relaunch after each puts Click away back.

- **Click Hotbar, then close it three ways.** Run `run N1`. From the gear, General shows Closes on as three segments (AX radio buttons or buttons Click away, Pointer leaves and Click Hotbar) and no Pin open; the fixture's file holds no `stayOpen`. A click on Click Hotbar logs `setting_changed` `stay_open=untilClicked` and `saved`, and the file's `settings.stayOpen` is `untilClicked` with `pinned` true. Settings closes and a click puts TextEdit in front. A shortcut open puts the shelf's window at layer 3 (kCGFloatingWindowLevel) at the logged frame, and Esc while it's key logs `hide` `esc`. A second open, then a click in TextEdit away from the shelf: no `hide` within 0.6 s, the window still at its frame, TextEdit in front. A click on Calculator's tile logs `launch`, Calculator comes to the front, no `hide` follows within 0.3 s, and the shelf's window stays at layer 3, above every Calculator window. The shortcut then logs `hide` `same_trigger`.
- **Pointer leaves.** Run `run N2`. Pointer leaves logs `stay_open=whilePointerInside`, and the file holds `whilePointerInside` with `pinned` false. The case reads the Dock's wait as the app does and records it (`dock` `leaveWait`). With the pointer parked below the menu bar at (200, 60), a shortcut open logs no `hide` for the wait plus 0.8 s. The pointer glides onto Calculator's tile; a click logs `launch`, Calculator comes to the front, and no `hide` follows within 0.5 s with the shelf still at its frame. The pointer then glides to 8 pt inside the shelf's top edge, rests 0.2 s, crosses it in one move and glides on to (200, 60): `hide` reason `pointer_left` follows between the wait minus 0.15 s and plus 0.5 s after the crossing, by the log's clock, and the shelf leaves AX.

## Gotchas

- A Click Hotbar shelf that lost focus to an outside click doesn't take keys again from a click on its background (becomesKeyOnlyIfNeeded), so N1 checks Esc right after a shortcut open, while the shelf is key.
- The tile click after the outside click lands on a shelf that isn't key, as 20m draws it. A launch that needs a first click to focus the shelf would show as a missing `launch` line.
- A click on Hotbar's Dock icon also closes a Click Hotbar shelf; N1 doesn't cover it.
- Pointer leaves follows the pointer with a tracking area on the shelf, so only real pointer motion counts: N2 glides the pointer in 10 ms steps rather than warping it.
- A 0.1 s glide takes about 0.5 s on the runner (run 48488674053), so N2 times the leave from a one-step crossing of the edge, not from the end of a glide that left the shelf partway through.
- A change to the Dock's auto-hide timing applies from the next open, not to a shelf already showing. N2 doesn't change it.
