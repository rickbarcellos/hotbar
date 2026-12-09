# Hotbar verification map

This directory is the maintained source for verifying what a Hotbar user sees and feels: the shelf opening, closing, taking or leaving focus, and where it lands across the Dock, Spaces, Stage Manager and displays, plus the pages it shows, moving between them, launching from them and filling them. Case ids A to G match the S2 checklist (`hotbar_studio/03_build/spikes/s2_focus_spaces/CHECKLIST.md`), H covers the page M2 added and the pages M3 added, J covers filling and arranging pages, missing apps and library recovery (M4), and `.agents/skills/verify-hotbar/scripts/hd run <ID>` drives it.

## Baseline preconditions

- Drive on the hosted CI runner (`.github/workflows/e2e.yml`) by default. On Rick's Mac, only with his explicit OK in the current task, and only for cases a VM can't do.
- TextEdit and every other Hotbar build are quit.
- `.agents/skills/verify-hotbar/scripts/hd launch --app <app> --out <dir>` succeeded, and `.agents/skills/verify-hotbar/scripts/hd doctor --app <app>` returns `"ok": true`.
- The runner starts every case from this state: settings as snapshotted (plus the case's overrides), shelf closed on page 1, TextEdit frontmost on its untitled document with the caret at the end.

## Driving conventions

- Use the real user path only: the posted shortcut, a real mouse-up on the Dock icon, a real click outside. Never use AX `AXPress` on the Dock item or call the app's internals.
- Find the Dock item by its URL in the Dock's AX tree, never by position.
- Clicks are allowed only on the shelf, Hotbar's page menu, Hotbar's missing-app popover, this run's TextEdit, the Dock, bare desktop, or Finder (C1). A drag lets go only on the shelf or this run's TextEdit, and a Finder drag starts only on a Finder window. Scroll events go only to the shelf, with the pointer over its window. Typing goes only to a key shelf, this run's TextEdit, or Hotbar's open panel while Hotbar is frontmost and holds focus.
- A case that changes a setting declares it as its environment. The runner applies it and restores the snapshot afterwards.

## Proof and skip reporting

- A pass needs app-side evidence (`state.jsonl` lines) and outside evidence (frontmost from LaunchServices, focus and text from AX, the shelf window from CGWindowList matched to the logged frame, Spaces from SkyLight).
- Each case writes `cases/<ID>.json` with every check, its detail and the state-log line range.
- `blocked` carries the precondition or safety rule that stopped the case. It is never reported as a pass.
- Don't report a case as verified through a different entry point than the one it names.

## Feature entry contract

Each feature file has an H1, one paragraph of user-visible behaviour, then four H2s in order: `Sub-features` (case ids), `How to get to it (user POV)`, `Driving it with hotbar-drive` (preconditions, then the action, the command and the observable result), and `Gotchas`.

## Features

- [Shortcut](./shortcut.md): ⌃⌥⌘H opens without stealing focus, keys go to the shelf, Esc and the same shortcut close (A1–A4).
- [Dock click](./dock-click.md): open above the clicked icon, close and hand focus back to the app in front before, reopen swallow, magnification, auto-hide, left and right Dock (A5–A7, A10, B1–B6).
- [Outside click and launch](./outside-click-and-launch.md): a click elsewhere closes and leaves focus there, and an icon darkens on mouse-down and launches on mouse-up (A8, A9).
- [Reopen from elsewhere](./reopen.md): Finder, Spotlight, Apps and `open -a` anchor like the shortcut (C1–C4).
- [Full screen and Spaces](./spaces.md): no Space switch over full screen or on another desktop (D1–D4, E1–E2).
- [Stage Manager](./stage-manager.md): the stage stays and focus returns (F1–F3).
- [Two displays](./displays.md): right screen and per-display anchors (G1–G5).
- [Page and icons](./icons.md): the page from library.json in a real 6 × 4 grid, and the name label after a short rest (H1).
- [Pages](./pages.md): swipe and wheel flips, page dots, the title's page menu, and per-page shortcuts (H2–H6).
- [Filling pages](./filling.md): drag in from Finder, reorder, drag across pages and out, refused drops, missing apps, and library recovery (J1–J7).
