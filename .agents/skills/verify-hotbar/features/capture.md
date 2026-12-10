# Another app's capture

A screenshot tool (CleanShot X) freezes the screen under a borderless overlay that covers every display, sits above everything on every Space, takes the keyboard and activates its app, then goes away. The overlay going up, taking focus and handing it back never opens the shelf: it is not a Dock click, a reopen or a shortcut (P1). What opened it was a shared shortcut. Carbon sends a combination to every app that registered it without the exclusive option, and CleanShot's Capture Area on ⌥⌘1 was also the ⌥⌘1 Hotbar gave its first page by default, so one press ran the capture and opened page 1. Page shortcuts are now opt-in (DESIGN.md): the first page onboarding creates, a page Settings adds and the page a start-over library writes get none, and the user records one in Settings (P2, P3). Shortcuts a library already holds stay, so a combination the user records that another app also holds still reaches both apps. Hotbar can't see another app's non-exclusive registration: an exclusive test registration still succeeds while another app holds the combination (run 48601789905), so the recorder's "Used by another app" and the `hotkeys` line's failed list catch only exclusive holders.

## Sub-features

- `P1` a full-screen overlay from another app that takes the keyboard, activates and quits never opens the shelf.
- `P2` a first run registers nothing (no page shortcut, no toggle), so a capture stand-in's ⌥⌘1 reaches only the stand-in.
- `P3` a page added in Settings has no shortcut, so the stand-in's ⌥⌘4 never opens it; once the user records ⌥⌘4 for it (stand-in gone), ⌥⌘4 opens that page and closes it again.

## How to get to it (user POV)

- Set a screenshot tool's capture shortcut to ⌥⌘1 and press it on a fresh setup, with Hotbar running and its shelf hidden.
- Settings › Pages › +, then press the screenshot tool's shortcut; then record a shortcut on the new page's pill and press it.

## Driving it with hotbar-drive

Preconditions:

- Baseline: TextEdit frontmost, shelf closed on page 1, the fixture's ⌥⌘1 to ⌥⌘3 page shortcuts (a schema 1 file keeps them by position; they test the feature itself).

- **Overlay alone.** `.agents/skills/verify-hotbar/scripts/hd run P1` starts `hotbar-drive capture-stand-in --overlay-now --hold 1.2 --quit`: an accessory process that puts a window of the screen's size at the screen-saver level, on all Spaces, orders it front, activates itself, then hides and quits. The log gains no `trigger` and no `show`.
- **First run.** `run P2` relaunches with no library and empty preferences, as O1 does. The log gains `onboarding_opened` `welcome` and a `hotkeys` line with index 0. It starts the stand-in with `--hotkey opt+cmd+1` (a non-exclusive Carbon registration, as CleanShot's), puts TextEdit in front and presses ⌥⌘1. The stand-in's marker (`stand-ins/P2-hotkey.jsonl`) gains `pressed` and `overlay_up`, and the log gains no `trigger`, `show` or `onboarding_opened`.
- **Added page.** `run P3` opens Settings › Pages on the fixture and clicks + (AX Add page): `setting_changed` `page_added` and `saved`, no `hotkeys` line, the file's fourth page is Untitled with no `shortcut`, and its pill reads Record. With the stand-in on ⌥⌘4, the press reaches only the stand-in. After stopping it, the case records ⌥⌘4 on the Untitled pill (`shortcut_recorded` `available`, `hotkeys` index 5, file key code 21 with modifiers 5); ⌥⌘4 then shows the added page (`trigger: page_shortcut`) and closes it with `same_trigger`.

## Gotchas

- Before the opt-in change (f62c419 and main 0ea97de), a fresh setup's first page held ⌥⌘1 and a page added in Settings the lowest free ⌥⌘N; the earlier P2 and P3 (a stand-in on ⌥⌘1 against the fixture's ⌥⌘1) opened the shelf with the stand-in's overlay up in both registration orders (runs 48598725256 and 48601789905).
- P2 and P3 run inside `restoringFixture`, which relaunches Hotbar on the fixture so the later cases start clean; the baseline page reset presses ⌥⌘1.
- The stand-in's overlay is a plain borderless window, which can't become key; `overlay_state` records `key: false` with `app_active: true`. P1 covers the activation and the overlay, not a key overlay.
