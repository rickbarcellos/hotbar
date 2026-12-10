# Two displays

The shelf opens on the display under the pointer. With Settings › Placement on Dock icon and Alignment Centre (the defaults, and the fixture's), a Dock click on the external opens above that icon, and each display remembers its own Dock-click point for the shortcut, the page shortcuts and other reopens. Both displays open on the same last committed page. The Show shelf shortcut (⌃⌥⌘H in the fixture; a first run has none until onboarding records one) on the other display while the shelf is open closes it rather than moving it, and no case covers that. An edit, or the notice closing, resizes the shelf on the display it's on, even when an icon was let go on the other display ([Filling pages](./filling.md)). A display change logs `screen_changed`, re-reads the Dock's settings, rebuilds Hotbar's invisible anchor windows, re-renders the icons if the sharpest display's scale changed, and moves an open shelf to the display under the pointer. Dock-click points survive the change unadjusted, so after a re-arrangement the shelf can sit clamped at a display's edge until that display's next Dock click. Alignment Left or Right puts the shelf beside the Dock-click point instead of centred on it, Screen centre ignores it, and Free opens at a per-display origin measured from the screen's corner ([Settings](./settings.md)). A full-screen app on one display doesn't make the other switch Spaces.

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

- Two displays connected (`doctor` lists them). G1–G4 are blocked with "needs a second display; one is connected" otherwise. The CI runner has one Apple Virtual display, so G1–G4 run only on Rick's Mac. G5 is blocked everywhere.
- The cases treat the non-main display as the external. If the external is the main display, G1–G4 run on the built-in instead, and G4's full screen lands on the external. In that layout the harness's external and built-in can be the same display, so G3 compares a display with itself and proves nothing per display; make the built-in the main display before trusting G3.
- G2 and G3 keep the snapshot's Dock orientation, so start with a bottom Dock. The runner moves the Dock to the external by pushing that display's bottom edge, and with a side Dock the case reports blocked ("the Dock did not move to <display>").

- **Right screen.** Run `run G1`. The pointer glides to the external's centre. `show` logs `screen` equal to the external's display id, and the shelf window lies inside the external's bounds.
- **Dock on the external.** Run `run G2`. The runner pushes against the external's bottom edge until the Dock's AX list is hosted there, then clicks the icon. `show` logs the external's id and sits above the clicked icon. The case moves the Dock back afterwards.
- **Per-display anchors.** Run `run G3`. It expects a shortcut on the external to log the frame of its Dock click, and a shortcut on the built-in to log the built-in's last Dock-click frame, or a shelf centred on the built-in's midX when the built-in has no Dock click.
- **Full screen on one.** Run `run G4`. TextEdit goes full screen on the main display (the built-in on Rick's Mac) and the pointer moves to the other display. The shortcut opens there, the app logs no `space_changed`, and SkyLight's Space map is unchanged on both displays.
- **Display change.** G5 reports blocked. It needs a physical unplug or a display re-arrangement, and re-arranging changes a setting outside the run's snapshot.

## Gotchas

- G3 looks for the built-in's last Dock-click `show` anywhere in the state log, but the app keeps Dock-click points in memory only. If that click ran under another Dock (auto-hide in B4, a side Dock in B5 or B6, full screen in D3 or D4), or before a J, K, L, M or N case relaunched the app, G3 can fail with the app right. Run G3 after a fresh `launch`, or with only G cases, until it records its own built-in Dock click first. That change needs a two-display run to prove, so it isn't made yet.
- Moving the Dock between displays is pointer state, not a setting, so the snapshot doesn't restore it. If G2 or G3 stops after moving it, the cases after it run with the Dock on the external until the run moves it back after its last case. An aborted run or a crash skips that, and `cleanup.json` reports `dock_host_matches_start: false`.
- A display without the Dock gets an estimated Dock band, tile size + 30 pt along the Dock's edge. The shelf sits clear of it, centred until that display gets a Dock click. An outside click in that band hands focus back, a left press there also starts the swallow window (a pinned shelf ignores outside clicks), and a Finder or `open` reopen with the pointer there logs `trigger` `dock` and saves a Dock-click point. No case covers it.
- `screen_changed` carries the shelf's frame from before it moves, so read the moved frame with `hd observe`.
