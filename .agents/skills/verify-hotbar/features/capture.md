# Another app's capture

A screenshot tool (CleanShot X) freezes the screen under a borderless overlay that covers every display, sits above everything on every Space, takes the keyboard and activates its app, then goes away. None of that opens the shelf: the overlay going up, taking focus and handing it back is not a Dock click, a reopen or a shortcut. What used to open it was the tool's own capture shortcut. Carbon sends a combination to every app that registered it, and CleanShot's Capture Area on ⌥⌘1 is also the default shortcut of Hotbar's first page, so one press ran the capture and opened page 1. Hotbar now never shares a combination. One that another app already holds is skipped when Hotbar registers. A press of one that another app took later goes to that app only: Hotbar gives the combination up and logs it on the `hotkeys` line. Its other shortcuts, the Show shelf shortcut and Dock clicks keep working.

## Sub-features

- `P1` a full-screen overlay from another app that takes the keyboard, activates and quits never opens the shelf.
- `P2` another app registers ⌥⌘1 after Hotbar: the press reaches only that app, Hotbar lets ⌥⌘1 go, and ⌃⌥⌘H, ⌥⌘2 and a Dock click still open or turn the shelf.
- `P3` another app holds ⌥⌘1 before Hotbar starts: Hotbar skips it at launch and the press opens nothing; with that app gone, the next launch takes ⌥⌘1 back.

## How to get to it (user POV)

- Set a screenshot tool's capture shortcut to one of Hotbar's page shortcuts (⌥⌘1 for page 1) and press it, with Hotbar running and its shelf hidden.

## Driving it with hotbar-drive

Preconditions:

- Baseline: TextEdit frontmost, shelf closed on page 1, the fixture's ⌥⌘1 to ⌥⌘3 page shortcuts.

- **Overlay alone.** `.agents/skills/verify-hotbar/scripts/hd run P1` starts `hotbar-drive capture-stand-in --overlay-now --hold 1.2 --quit`: an accessory process that puts a window of the screen's size at the screen-saver level, on all Spaces, makes it key, activates itself, then hides and quits. The log gains no `trigger` and no `show`.
- **Taken after Hotbar.** `run P2` starts the stand-in with `--hotkey opt+cmd+1` (a non-exclusive Carbon registration, as CleanShot's) while Hotbar runs, then presses ⌥⌘1 twice. The stand-in's marker (`stand-ins/P2-hotkey.jsonl`) gains `pressed` and `overlay_up` each time, the log gains no `trigger` or `show`, and a `hotkeys` line names ⌥⌘1 in its reason. Then ⌃⌥⌘H shows (`trigger: hotkey`), ⌥⌘2 logs `page` for page 2, and a Dock click shows (`trigger: dock`). The stand-in also times the press-time check (give up, exclusive test, take back) over 200 rounds and the case notes it.
- **Taken before Hotbar.** `run P3` starts the stand-in first, relaunches Hotbar on the fixture, and checks the launch `hotkeys` line names ⌥⌘1 and the press opens nothing. It stops the stand-in, relaunches again, and ⌥⌘1 shows page 1 (`trigger: page_shortcut`).

## Gotchas

- Before the fix (f62c419 and main 0ea97de), P2 and P3 fail: the press opens the shelf on page 1 while the stand-in's overlay is up.
- A combination Hotbar gave up stays off until the next reconcile (a library change, a recorder session, a relaunch). P2 and P3 run inside `restoringFixture`, which relaunches Hotbar so the later cases have ⌥⌘1 again; the baseline page reset presses ⌥⌘1.
- The stand-in activates with `activate(ignoringOtherApps:)` from a command-line process; whether it really took the front is in the `overlay_state` marker line and a note, not a check.
- An app that unregisters its own shortcut inside its press handler before Hotbar's handler runs would slip past the press-time check. The stand-in keeps its registration, as CleanShot is expected to; a real CleanShot repro is a hardware check.
