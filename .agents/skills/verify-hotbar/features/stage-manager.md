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

- The runner turns Stage Manager on with its Control Center toggle, as a user does: an AX press on the Control Center menu bar item, then on the **Stage Manager** checkbox. The first time on a Mac, macOS shows a Stage Manager onboarding window and leaves Stage Manager off until it is confirmed, so the runner presses **Turn On Stage Manager** there. WindowManager's `GloballyEnabled` preference is the readout. The next case's baseline, or cleanup, turns Stage Manager off the same way. The `stage-manager` step in `steps.jsonl` records the toggle's values and the onboarding.

- **Shortcut.** Run `run F1`. TextEdit stays in front, its window frame from CGWindowList is unchanged, and no Space changes.
- **Dock.** Run `run F2`. TextEdit's frame is unchanged while the shelf is open. Esc logs `hide` with `esc`, and TextEdit is back in front.
- **Launch.** Run `run F3`. It expects `hide` with `launch` and Calculator in front. The case notes TextEdit's and Calculator's window frames, and the runner terminates the Calculator it caused. On the real app F3 reports blocked until M2, because the M1 shelf shows placeholder tiles with nothing to launch.

## Gotchas

- Writing `GloballyEnabled` directly changes nothing live. Only the Control Center toggle turns Stage Manager on or off.
- "The stage doesn't change" is proven by the staged window's frame and the Space map. On the CI runner the screenshots show it too.
- F2 fails, a product bug. The Dock click activates Hotbar, and Stage Manager starts a new stage: TextEdit's window moves into the strip at the left edge (in run 48142809270, 586 × 488 at (79, 56) became 63 × 97 at (16, 350)). Esc hands focus back to TextEdit. F1 passes because the shortcut doesn't activate the app.
