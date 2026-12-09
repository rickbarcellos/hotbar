# Two displays

The shelf opens on the display under the pointer. A Dock click on the external opens above that icon, and each display remembers its own Dock-click point for the shortcut, the page shortcuts and other reopens. Both displays open on the same last committed page. A display change logs `screen_changed`, rebuilds the anchors, re-renders the icons at the sharpest scale, and moves an open shelf to the display under the pointer. A full-screen app on one display doesn't make the other switch Spaces.

## Sub-features

- `G1` opens with the shortcut on the external when the pointer is there.
- `G2` opens above the clicked icon on the external when the Dock is there.
- `G3` keeps anchors per display: the external reuses its Dock-click point, and the built-in uses its own point or its Dock midpoint.
- `G4` opens with the shortcut on the other display while one display shows a full-screen app, with no Space switch on either.
- `G5` stays on a visible screen after a display change.

## How to get to it (user POV)

- Move the pointer to a display and press the shortcut.
- Push the pointer against a display's bottom edge to bring the Dock there, then click Hotbar.

## Driving it with hotbar-drive

Preconditions:

- Two displays connected (`doctor` lists them). G1–G4 are blocked with "needs a second display; one is connected" otherwise. The CI runner has one 1024 × 768 Apple Virtual display, so G1–G4 run only on Rick's Mac. G5 is blocked everywhere.
- G2 and G3 need the Dock at the bottom: the runner moves it to the external by pushing a bottom edge.

- **Right screen.** Run `run G1`. The pointer glides to the external's centre. `show` logs `screen` equal to the external's display id, and the shelf window lies inside the external's bounds.
- **Dock on the external.** Run `run G2`. The runner pushes against the external's bottom edge until the Dock's AX list is hosted there, then clicks the icon. `show` logs the external's id and sits above the clicked icon. The case moves the Dock back afterwards.
- **Per-display anchors.** Run `run G3`. It expects a shortcut on the external to log the frame of its Dock click, and a shortcut on the built-in to log the built-in's last Dock-click frame, or a shelf centred on the built-in's midX when the built-in has no Dock click.
- **Full screen on one.** Run `run G4`. TextEdit goes full screen on the main display (the built-in on Rick's Mac) and the pointer moves to the other display. The shortcut opens there, the app logs no `space_changed`, and SkyLight's Space map is unchanged on both displays.
- **Display change.** G5 reports blocked. It needs a physical unplug or a display re-arrangement, and re-arranging changes a setting outside the run's snapshot.

## Gotchas

- G3 looks for the built-in's last Dock-click `show` anywhere in the state log. Under `run all` that line can come from B4 to B6, which used an auto-hidden or side Dock, so G3 can fail with the app right. Run G3 after a fresh `launch`, or with only G cases, until it records its own built-in Dock click first. That change needs a two-display run to prove, so it isn't made yet.
- Moving the Dock between displays is pointer state, not a setting, so the snapshot doesn't restore it. If G2 or G3 stops after moving it, the cases after it run with the Dock on the external until the run moves it back after its last case. An aborted run or a crash skips that, and `cleanup.json` reports `dock_host_matches_start: false`.
