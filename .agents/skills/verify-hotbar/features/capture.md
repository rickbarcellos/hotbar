# Another app's capture

A screenshot tool (CleanShot X) freezes the screen under a borderless overlay that covers every display, sits above everything on every Space, takes the keyboard and activates its app, then goes away. The overlay going up, taking focus and handing it back never opens the shelf: it is not a Dock click, a reopen or a shortcut (P1). What does open it is a shared shortcut. Carbon sends a combination to every app that registered it without the exclusive option, and CleanShot's Capture Area on ⌥⌘1 is also the default shortcut of Hotbar's first page, so one press runs the capture and opens page 1 (P2, P3). Hotbar can't see another app's non-exclusive registration: an exclusive test registration still succeeds while another app holds the combination, so the recorder's "Used by another app" and the `hotkeys` line's failed list catch only exclusive holders.

## Sub-features

- `P1` a full-screen overlay from another app that takes the keyboard, activates and quits never opens the shelf.
- `P2` another app registers ⌥⌘1 after Hotbar: the press should reach only that app, and ⌃⌥⌘H, ⌥⌘2 and a Dock click still open or turn the shelf.
- `P3` another app holds ⌥⌘1 before Hotbar starts: the press should open nothing; with that app gone, the next launch has ⌥⌘1 again.

## How to get to it (user POV)

- Set a screenshot tool's capture shortcut to one of Hotbar's page shortcuts (⌥⌘1 for page 1) and press it, with Hotbar running and its shelf hidden.

## Driving it with hotbar-drive

Preconditions:

- Baseline: TextEdit frontmost, shelf closed on page 1, the fixture's ⌥⌘1 to ⌥⌘3 page shortcuts.

- **Overlay alone.** `.agents/skills/verify-hotbar/scripts/hd run P1` starts `hotbar-drive capture-stand-in --overlay-now --hold 1.2 --quit`: an accessory process that puts a window of the screen's size at the screen-saver level, on all Spaces, orders it front, activates itself, then hides and quits. The log gains no `trigger` and no `show`.
- **Taken after Hotbar.** `run P2` starts the stand-in with `--hotkey opt+cmd+1` (a non-exclusive Carbon registration, as CleanShot's) while Hotbar runs, then presses ⌥⌘1 twice. The stand-in's marker (`stand-ins/P2-hotkey.jsonl`) gains `pressed` and `overlay_up` each time. The case wants no `trigger` or `show` and a `hotkeys` line naming ⌥⌘1. Then ⌃⌥⌘H shows (`trigger: hotkey`), ⌥⌘2 logs `page` for page 2, and a Dock click shows (`trigger: dock`). The stand-in also times a give-up, exclusive-test, take-back round trip over 200 rounds and the case notes it.
- **Taken before Hotbar.** `run P3` starts the stand-in first, relaunches Hotbar on the fixture, wants the launch `hotkeys` line to name ⌥⌘1 and the press to open nothing. It stops the stand-in, relaunches again, and ⌥⌘1 shows page 1 (`trigger: page_shortcut`).

## Gotchas

- P2 and P3 fail on f62c419 and main 0ea97de by design: the press opens the shelf on page 1 while the stand-in's overlay is up (runs 48598725256 and 48601789905). An exclusive test before registering and on each press changed nothing (48601789905), because the test registration succeeds while the stand-in holds ⌥⌘1.
- P2 and P3 run inside `restoringFixture`, which relaunches Hotbar so the later cases start clean; the baseline page reset presses ⌥⌘1.
- The stand-in's overlay is a plain borderless window, which can't become key; `overlay_state` records `key: false` with `app_active: true`. P1 covers the activation and the overlay, not a key overlay.
