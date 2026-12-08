# Dock click

Clicking Hotbar's Dock icon opens the shelf above that icon, or beside it for a side Dock. Hotbar becomes active, as any Dock click makes it. A second click, or Esc, closes it and hands focus back. A Dock click that lands right after an outside click in the Dock band is swallowed rather than reopening.

## Sub-features

- `A5` opens centred on the clicked icon, above the Dock.
- `A6` closes on a second Dock click, stays closed, and hands focus back.
- `A7` closes on Esc after a Dock click and returns focus.
- `B1` swallows a Dock click while open: the shelf closes and stays closed.
- `B2` doesn't swallow after an outside click away from the Dock band, even within 500 ms.
- `B3` keeps magnified Dock icons under the shelf.
- `B4` sits above an auto-hidden Dock, and after the Dock hides the shortcut reuses that point.
- `B5` and `B6` open beside a left or right Dock at the click height, and the shortcut reuses that point.

## How to get to it (user POV)

- Click the Hotbar icon in the Dock, revealing it first if it auto-hides.

## Driving it with hotbar-drive

Preconditions:

- Baseline, and the target's Dock item exists (`doctor` prints `dock_item`).

- **Open from the Dock.** Run `.agents/skills/verify-hotbar/scripts/hd click-dock` (`run A5`). It reads the item frame from the Dock's AX tree by URL. An auto-hidden Dock is revealed by pushing the pointer against its edge until the AX list frame is on screen. The pointer then follows the icon while magnification moves it, and a real mouse-down and mouse-up land on it. The log gains `show` with `trigger: dock`. The shelf's midX equals the click x (unless clamped at a screen edge), its bottom sits above the revealed Dock's top, and `lsappinfo` shows the app in front.
- **Close from the Dock.** Click again (`run A6`). The log gains `hide` and no `show` follows within 1 s, and TextEdit is in front again.
- **Esc after a Dock click.** Run `run A7`. The log gains `hide` with reason `esc`, TextEdit is in front, and `def` lands in TextEdit.
- **Swallow.** Open with the shortcut, then click the Dock icon (`run B1`). The log gains `hide` and either a `trigger` with reason `swallowed` or a close as `same_trigger`, with no `show` within 1 s.
- **No swallow away from the band.** With auto-hide off, open with the shortcut, click bare desktop, and click the Dock icon at once (`run B2`). `hide` with `outside_click` is followed by `trigger` and `show` with `dock`, less than 500 ms apart by `t_ns`.
- **Magnification.** With magnification on, open from the Dock and sweep the pointer along it (`run B3`). At each of 15 points, CGWindowList orders the shelf in front of every Dock window it overlaps.
- **Auto-hide.** Run `run B4`. The Dock-click frame sits above the revealed Dock. After the pointer leaves, the AX list frame goes off screen, and a shortcut press logs the same frame.
- **Side Docks.** Run `run B5` (left) and `run B6` (right). The runner sets the orientation through CoreDock. The shelf sits beside the Dock list, centred on the click y, and the shortcut logs the same frame. The next case's baseline, or cleanup, puts the Dock back.

## Gotchas

- With magnification on, icons move under the pointer. `click-dock` re-reads the item frame until it stops moving before it clicks.
- B2 turns auto-hide off for the case, because revealing a hidden Dock takes longer than the 500 ms window. On a Mac with no bare desktop on any display, B2 is blocked.
- Clicking bare desktop with "Click wallpaper to reveal desktop" on can move windows aside. The next baseline brings TextEdit back to the front.
- B3 proves stacking, not pixels, on Rick's Mac, where screen capture isn't granted. On the CI runner `--screenshots` adds pixels.
- On macOS 27 the revealed floating Dock is taller than the auto-hide band `max(tileSize, 48) + 16`. With tile size 66 it measured 93 pt on the built-in display and 96 pt on the external. A5, B4 and G2 fail by 3 to 6 pt in both apps until `Placement` accounts for it (`RESULTS_E2E.md` in the S2 spike).
- With two displays, a left or right Dock lives on the outer display, so B5 and B6 may run on the external one.
