# Stage Manager

With Stage Manager on, opening the shelf leaves the current stage alone. From the shortcut, the staged app stays frontmost while the shelf takes the keys. A Dock click makes Hotbar active, as any Dock click does. Closing hands focus back to the staged app.

## Sub-features

- `F1` opens with the shortcut over a staged app: the stage doesn't change and the app stays frontmost. F1 doesn't check keys; A1–A4 cover them without Stage Manager.
- `F2` opens from a Dock click: the stage stays, and closing hands focus back.
- `F3` launches from the shelf, and the case notes what Stage Manager does with the launched app.

## How to get to it (user POV)

- Turn Stage Manager on in Control Center, then open with the Show shelf shortcut (⌃⌥⌘H in the fixture) or the Dock icon. A page shortcut opens like ⌃⌥⌘H, and a reopen from Finder, Spotlight or `open -a` activates Hotbar like a Dock click. No case covers those two with Stage Manager on.

## Driving it with hotbar-drive

Preconditions:

- The runner turns Stage Manager on with its Control Center toggle, as a user does: an AX press on the Control Center menu bar item, then on the **Stage Manager** toggle, only if it isn't already in the wanted state. The first time on a Mac, macOS shows a Stage Manager onboarding window and leaves Stage Manager off until it is confirmed, so the runner presses the onboarding window's default button (or its Turn On, Continue or Get Started button) and records the label it pressed. WindowManager's `GloballyEnabled` preference is the readout. The next case's baseline, or the run's closing baseline, puts Stage Manager back the same way, to how it was when `launch` ran, and logs a `stage-manager` step in `steps.jsonl` with the toggle's values and the onboarding. Cleanup also restores it, but records only `stage_manager` in `cleanup.json`'s `settings_changed_back`. If Stage Manager is still off after the baseline, the case reports `blocked` with that setup error. A blocked case leaves the job green, so read the statuses in `cases/F*.json`, not the job colour.
- F3 opens with the shortcut on page 1 of the fixture library that `launch` writes (the baseline page reset puts it there) and reports blocked without Calculator.

- **Shortcut.** Run `run F1`. TextEdit stays in front, its window frame from CGWindowList is unchanged, and no Space changes.
- **Dock.** Run `run F2`. TextEdit's frame is unchanged while the shelf is open. Esc logs `hide` with `esc` and `hand_back` with `app` `com.apple.TextEdit`. TextEdit is back in front with AX keyboard focus, and no `app_activated` names Finder for 0.6 s (the same checks as A10).
- **Launch.** Run `run F3`. It expects `hide` with `launch` and Calculator in front. The case notes TextEdit's and Calculator's window frames, and the runner terminates the Calculator it caused.

## Gotchas

- Writing `GloballyEnabled` directly changes nothing live. Only the Control Center toggle turns Stage Manager on or off.
- "The stage doesn't change" is proven by the staged window's frame (F1, F2) and, for F1, the Space map. On the CI runner the screenshots show it too.
- F2 depends on Hotbar's anchor windows. A Dock click activates Hotbar, and when the newly active app has no window on the current stage, Stage Manager starts a new stage and moves TextEdit's window into the strip (in run 48142809270, 586 × 488 at (79, 56) became 63 × 97 at (16, 350)). `ShelfController.placeAnchors()` keeps one invisible, click-through 1-pt window per display on every Space, so F2 passes from 3b3570e on (run 48154429949). If F2 fails again, check that the anchors are on screen first. F1 never activates the app, so it passes either way.
- Locate… and Show File also change the active app while the shelf is open ([Filling pages](./filling.md)), and no case covers them with Stage Manager on.
