# Hotbar verification map

This directory is the maintained source for verifying what a Hotbar user sees and feels: the shelf opening, closing, taking or leaving focus, and where it lands across the Dock, Spaces, Stage Manager and displays, plus the pages it shows, moving between them, launching from them and filling them. Case ids A to G match the S2 checklist (`hotbar_studio/03_build/spikes/s2_focus_spaces/CHECKLIST.md`), H covers the page M2 added and the pages M3 added, J covers filling and arranging pages, missing apps and library recovery (M4), K, L and M cover Settings, search, number keys, the filter, the ask card and Feedback (M5), N covers Closes on, T covers File Tray, O covers first-run onboarding, P covers another app's capture overlay and shortcut, R covers the app language, U lists the updater's manual checks and the update question's driven cases, and `.agents/skills/verify-hotbar/scripts/hd run <ID>` drives it.

## Baseline preconditions

- Drive on the hosted CI runner (`.github/workflows/e2e.yml`) by default. On Rick's Mac, only with his explicit OK in the current task, and only for cases a VM can't do.
- TextEdit and every other Hotbar build are quit.
- `.agents/skills/verify-hotbar/scripts/hd launch --app <app> --out <dir>` succeeded, and `.agents/skills/verify-hotbar/scripts/hd doctor --app <app>` returns `"ok": true`.
- The runner starts every case from this state: settings as snapshotted (plus the case's overrides), shelf closed on page 1, TextEdit frontmost on its untitled document with the caret at the end. The app's own preferences domain started the run empty.

## Driving conventions

- Use the real user path only: the posted shortcut, a real mouse-up on the Dock icon, a real click outside. Never use AX `AXPress` on the Dock item or call the app's internals.
- Find the Dock item by its URL in the Dock's AX tree, never by position.
- Clicks are allowed only on the shelf, Hotbar's menus (the page menu, the filter menu, a menu-bar menu), Hotbar's missing-app popover, Hotbar's Settings, Feedback and onboarding windows, Hotbar's menu-bar items while Hotbar is frontmost, this run's TextEdit and its menu-bar items (A13), the Dock, bare desktop, or Finder (C1). B7's middle-button press lands only on bare desktop or the Dock's own background. A drag lets go only on the shelf or this run's TextEdit, and a Finder drag starts only on a Finder window. Scroll events go only to the shelf, with the pointer over its window. Typing and ⌘F go only to a key shelf, this run's TextEdit, or Hotbar's own windows while Hotbar is frontmost and holds focus.
- Feedback is never sent to production. Only M4 sends, to a listener the driver runs on localhost.
- A case that changes a setting declares it as its environment. The runner applies it and restores the snapshot afterwards.

## Proof and skip reporting

- A pass needs app-side evidence (`state.jsonl` lines) and outside evidence (frontmost from LaunchServices, focus and text from AX, the shelf window from CGWindowList matched to the logged frame, Spaces from SkyLight).
- Each case writes `cases/<ID>.json` with every check, its detail and the state-log line range.
- `blocked` carries the precondition or safety rule that stopped the case. It is never reported as a pass.
- Don't report a case as verified through a different entry point than the one it names.

## Feature entry contract

Each feature file has an H1, one paragraph of user-visible behaviour, then four H2s in order: `Sub-features` (case ids), `How to get to it (user POV)`, `Driving it with hotbar-drive` (preconditions, then the action, the command and the observable result), and `Gotchas`.

## Features

- [App language](./localization.md): Portuguese setup, Portuguese Settings and Feedback, a Companion pair across language changes, and an English library read in Portuguese and in the English fallback (R1–R4).
- [File Tray](./file-tray.md): park files and folders from Finder, another app or the Dock icon, let go anywhere on the shelf, navigate, then drag out copies, as a pile or one from its list, to a folder, an app or a web page, with each way of closing, on another desktop and over a full-screen app, between disks, at 1 GB, after the original moved, and from an app that makes its files at the drop (T1–T18).
- [Shortcut](./shortcut.md): ⌃⌥⌘H opens without stealing focus, keys go to the shelf, Esc and the same shortcut close, and keys typed during a launch stay with the front app (A1–A4, A11).
- [Dock click](./dock-click.md): open above the clicked icon, close and hand focus back to the app in front before, reopen swallow, magnification, auto-hide, left and right Dock, another button in the Dock band, another app's icon (A5–A7, A10, A12, B1–B7).
- [Outside click and launch](./outside-click-and-launch.md): a click elsewhere closes and leaves focus there, a menu-bar click closes and keeps the menu, and an icon darkens on mouse-down and launches on mouse-up (A8, A9, A13).
- [Reopen from elsewhere](./reopen.md): Finder, Spotlight, Apps and `open -a` anchor like the shortcut, and Esc hands focus back to the app in front before (C1–C4).
- [Full screen and Spaces](./spaces.md): no Space switch over full screen or on another desktop, including with Settings left open on another desktop (D1–D4, E1–E3).
- [Stage Manager](./stage-manager.md): the stage stays and focus returns (F1–F3).
- [Two displays](./displays.md): right screen and per-display anchors (G1–G5).
- [Page and icons](./icons.md): the page from library.json in a real 6 × 4 grid, and the name label after a short rest (H1).
- [Pages](./pages.md): swipe and wheel flips, page dots, the title's page menu, per-page shortcuts, keyboard selection across pages, the Dock icon in the page's color, and a picture of the page to paste or save (H2–H9).
- [Filling pages](./filling.md): drag in from Finder, reorder, drag across pages and out, refused drops, missing apps, library recovery, and the right-click menus with Add App… (J1–J8).
- [Settings](./settings.md): the gear and ⌘, open Settings, Opacity and Placement apply, the recorder takes a new Show shelf shortcut, clears a page's and replaces another page's, a page with apps is deleted after a confirmation, a paired app opens its page with Show shelf, color, delete and reorder changes reach the Dock icon, a page moves by drag, keys and VoiceOver, and Organize… adds pages made from the apps on the Mac (K1–K13).
- [Updates](./updates.md): opt-in checks and explicit installation in the public release and the loopback rehearsal copies (U1–U4, manual), the one-time question after setup or at the next launch (U5, U6) and the news of an update (U7, U8), on e2e.yml's `updater` build.
- [Search, number keys and the filter](./search-and-filter.md): typing searches every page, digits darken and open tiles and open results, ⌘F's Running filter, × and the Esc order, and the empty search field (L1–L4).
- [Closes on](./closes-on.md): Click Hotbar floats and stays open through an outside click and a launch, Esc and the shortcut close it; Pointer leaves waits for the pointer, stays through a launch and closes as an auto-hiding Dock starts to hide, which N3 measures. A drag never closes the shelf, and while adding apps it stays open until Done, with Settings beside it (N1–N7).
- [The ask card and Feedback](./ask-card-and-feedback.md): the card on the second day only, and Feedback from the card, Help and Settings, with a failed and a sent request to a local listener, and the email check (M1–M5).
- [Onboarding](./onboarding.md): a fresh library opens the first-run window; every step asks, writes its answer and resumes after a quit with its pick kept; Number keys and Closes on wait for a pick; First page makes pages from the apps on the Mac after a choice, and lets people fix them; Skip leaves no shortcut and an empty page; until Done a Dock click brings the window back; the recorder's Used by, Replace and Try it (O1–O6).
- [Another app's capture](./capture.md): a screenshot tool's full-screen overlay never opens the shelf, and page shortcuts are opt-in, so a fresh setup or an added page holds none for a capture shortcut to collide with (P1–P3).
