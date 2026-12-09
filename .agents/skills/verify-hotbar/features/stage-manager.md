# Stage Manager

With Stage Manager on, opening the shelf leaves the current stage and its app's focus alone, and closing hands focus back to the staged app.

## Sub-features

- `F1` opens with the shortcut over a staged app: the stage doesn't change and the app keeps focus.
- `F2` opens from a Dock click: the stage stays, and closing hands focus back.
- `F3` launches from the shelf, and the case notes what Stage Manager does with the launched app.

## How to get to it (user POV)

- Turn Stage Manager on in Control Center, then use either trigger.

## Driving it with hotbar-drive

Preconditions:

- The runner turns Stage Manager on with its Control Center toggle, as a user does: an AX press on the Control Center menu bar item, then on the **Stage Manager** toggle, only if it isn't already in the wanted state. The first time on a Mac, macOS shows a Stage Manager onboarding window and leaves Stage Manager off until it is confirmed, so the runner presses the onboarding window's default button (or its Turn On, Continue or Get Started button) and records the label it pressed. WindowManager's `GloballyEnabled` preference is the readout. The next case's baseline, or cleanup, puts Stage Manager back the same way, to how it was when `launch` ran. The `stage-manager` step in `steps.jsonl` records the toggle's values and the onboarding. A case stops with a setup error if Stage Manager is still off after the baseline.
- F3 opens with the shortcut on page 1 of the fixture library that `launch` writes (the baseline page reset puts it there) and reports blocked without Calculator.

- **Shortcut.** Run `run F1`. TextEdit stays in front, its window frame from CGWindowList is unchanged, and no Space changes.
- **Dock.** Run `run F2`. TextEdit's frame is unchanged while the shelf is open. Esc logs `hide` with `esc` and `hand_back` with `app` `com.apple.TextEdit`. TextEdit is back in front with AX keyboard focus, and no `app_activated` names Finder for 0.6 s (the same checks as A10).
- **Launch.** Run `run F3`. It expects `hide` with `launch` and Calculator in front. The case notes TextEdit's and Calculator's window frames, and the runner terminates the Calculator it caused.

## Gotchas

- Writing `GloballyEnabled` directly changes nothing live. Only the Control Center toggle turns Stage Manager on or off.
- "The stage doesn't change" is proven by the staged window's frame (F1, F2) and, for F1, the Space map. On the CI runner the screenshots show it too.
- F2 depends on Hotbar's anchor windows. A Dock click activates Hotbar, and when the newly active app has no window on the current stage, Stage Manager starts a new stage and moves TextEdit's window into the strip (in run 48142809270, 586 × 488 at (79, 56) became 63 × 97 at (16, 350)). `ShelfController.placeAnchors()` keeps one invisible, click-through 1-pt window per display on every Space, so F2 passes from 3b3570e on (run 48154429949). If F2 fails again, check that the anchors are on screen first. F1 never activates the app, so it passes either way.
