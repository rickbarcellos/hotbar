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

- The runner turns Stage Manager on by writing `com.apple.WindowManager GloballyEnabled` (restored from the snapshot afterwards). The case is blocked unless WindowManager windows then appear in CGWindowList.

- **Shortcut.** Run `run F1`. TextEdit stays in front, its window frame from CGWindowList is unchanged, and no Space changes.
- **Dock.** Run `run F2`. TextEdit's frame is unchanged while the shelf is open. Esc logs `hide` with `esc`, and TextEdit is back in front.
- **Launch.** Run `run F3`. It expects `hide` with `launch` and Calculator in front. The case notes TextEdit's and Calculator's window frames, and the runner terminates the Calculator it caused.

## Gotchas

- Whether WindowManager applies the preference without UI is checked live on each run, never assumed.
- "The stage doesn't change" is proven by the staged window's frame and the Space map, not by pixels.
