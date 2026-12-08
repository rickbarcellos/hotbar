# Outside click and launch

A click anywhere outside the shelf closes it and leaves focus where the click went. Clicking an icon on the shelf launches that app on mouse-up and closes the shelf.

## Sub-features

- `A8` closes on an outside click, and TextEdit keeps focus.
- `A9` launches an icon on mouse-up, and that app comes to the front.

## How to get to it (user POV)

- With the shelf open, click another window or the desktop.
- With the shelf open, click an app icon.

## Driving it with hotbar-drive

Preconditions:

- Baseline. For A9, note whether Calculator was already running, because only a Calculator this run started gets terminated.

- **Outside click.** Open with the shortcut, then click inside TextEdit away from the shelf (`run A8`). The runner checks that the window under the point is TextEdit's first. The log gains `hide` with reason `outside_click`, `lsappinfo` shows TextEdit in front, and AX keyboard focus is in TextEdit.
- **Launch.** Open with the shortcut and click the Calculator icon (`run A9`). The log gains `hide` with reason `launch`, and within 5 s `lsappinfo` shows `com.apple.calculator` in front. Then the runner terminates the Calculator it caused. On the real app A9 reports blocked until M2, because the M1 shelf shows placeholder tiles with nothing to launch.

## Gotchas

- Icon positions come from the stand-in's fixed grid (Safari first, Calculator second, 96 pt cells). When M2 adds launching, the real app needs its own icon recipe.
- A click point the shelf covers is skipped in favour of another TextEdit point. If none is free, the case is blocked.
