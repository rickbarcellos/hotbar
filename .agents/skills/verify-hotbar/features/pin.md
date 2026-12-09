# Pin open

Settings › General › Pin open (the first row of the Opacity group) keeps the shelf open. Pinned, the shelf floats above other windows (window level floating), takes keys only when it opens or a control in it needs them, and stays open through a click outside and a launch. The launched app comes to the front under it. Esc closes it while it has focus, and any trigger while it shows closes it at any time (`hide` `same_trigger`): the shortcut, Hotbar's Dock icon, a Finder, Spotlight or `open -a` reopen, or the shown page's own shortcut; another page's shortcut switches page. The gear still closes it as Settings opens, and the ask card's Send feedback as Feedback opens (`hide` `feedback`). Unpinned, the shelf behaves as it always did. The setting saves to the library at once and logs `setting_changed` `pinned=true` or `pinned=false`.

## Sub-features

- `N1` turns Pin open on in Settings, then checks the shelf floats, Esc closes it while key, an outside click and a launch leave it open, and the shortcut closes it (Paper 20k, 20l, 20m).

## How to get to it (user POV)

- Open Settings from the shelf's gear or ⌘, and switch on General › Pin open.

## Driving it with hotbar-drive

Preconditions:

- Baseline, with Calculator on the fixture's page 1. N1 relaunches on its own copy of the fixture (`libraries/N1/`), and the fixture relaunch after it unpins.

- **Pin, then close it three ways.** Run `run N1`. From the gear, General shows an AX switch (AXCheckBox) named Pin open, off. A click logs `setting_changed` `pinned=true` and `saved`, and the file's `settings.pinned` is true. Settings closes and a click puts TextEdit in front. A shortcut open puts the shelf's window at layer 3 (kCGFloatingWindowLevel) at the logged frame, and Esc while it's key logs `hide` `esc`. A second open, then a click in TextEdit away from the shelf: no `hide` within 0.6 s, the window still at its frame, TextEdit in front. A click on Calculator's tile logs `launch`, Calculator comes to the front, no `hide` follows within 0.3 s, and the shelf's window stays at layer 3, above every Calculator window. The shortcut then logs `hide` `same_trigger`.

## Gotchas

- A pinned shelf that lost focus to an outside click doesn't take keys again from a click on its background (becomesKeyOnlyIfNeeded), so N1 checks Esc right after a shortcut open, while the shelf is key.
- The tile click after the outside click lands on a shelf that isn't key, as 20m draws it. A launch that needs a first click to focus the shelf would show as a missing `launch` line.
- A click on Hotbar's Dock icon also closes a pinned shelf; N1 doesn't cover it.
