# Shortcut

The Show shelf shortcut (⌃⌥⌘H in the fixture, none on a first run until onboarding records one; Settings re-records it, K3) opens the shelf over whatever the user is doing without taking the menu bar. It opens on the page committed last since Hotbar launched (a flip, the page menu, a page shortcut or a held drag), which is page 1 after a launch, unless the app in front is paired with a page, which then opens ([Settings](./settings.md)). Keys go to the shelf while it is open, and Esc or the same shortcut closes it with focus where it was. Esc closes the missing-app popover first, then an open search, then a filter, and only then the shelf ([Search, number keys and the filter](./search-and-filter.md)), and Esc or the shortcut while an icon is lifted cancels the drag instead of removing the app ([Filling pages](./filling.md)). The shortcut also closes a shelf a Dock click, a page shortcut or a reopen opened. After a Dock click or a reopen, that close hands focus back (`hand_back`) as Esc does, and no case covers it.

## Sub-features

- `A1` opens with no focus theft: the front app keeps the menu bar.
- `A2` sends keys to the shelf, not the front app.
- `A3` closes on Esc and returns focus, so typing lands in the front app.
- `A4` closes on a second press of the same shortcut.
- `A11` leaves keys typed while Hotbar launches to the front app: the launch warm-up never makes the panel key (M5).

## How to get to it (user POV)

- Press the Show shelf shortcut (⌃⌥⌘H in the fixture unless re-recorded) anywhere.

## Driving it with hotbar-drive

Preconditions:

- Baseline: TextEdit frontmost with the caret at the end of its text, shelf closed.

- **Open.** Press the shortcut with `.agents/skills/verify-hotbar/scripts/hd key ctrl+opt+cmd+h` (or `.agents/skills/verify-hotbar/scripts/hd run A1`). The log gains `trigger` and `show` with `trigger: hotkey` and `frontmost: com.apple.TextEdit`, the open state (the latest visible line, usually `became_key`) keeps `frontmost: com.apple.TextEdit`, and no `app_activated` names the app. Outside, `lsappinfo` still reports TextEdit in front, a target window sits at the logged frame, and no Space changes.
- **Type into the shelf.** Run `.agents/skills/verify-hotbar/scripts/hd type q` while the shelf is open (`run A2`). The open state shows `panel_key: true` before the `q`, TextEdit's AX text is unchanged, and no `hide` is logged.
- **Esc.** Run `.agents/skills/verify-hotbar/scripts/hd key esc`, then `.agents/skills/verify-hotbar/scripts/hd type abc` (`run A3`). The log gains `hide` with reason `esc`, the shelf window is gone, TextEdit is in front, and its text is the old text plus `abc`.
- **Same shortcut.** Press the shortcut twice (`run A4`). The second press logs `hide` with reason `same_trigger`, no `app_activated` names the app, and TextEdit stays in front.
- **Typing through a launch.** Run `run A11`. It quits the app and opens it again on a fresh copy of the fixture, and from the moment it asks LaunchServices to open it, it types `typedwhilelaunching` into TextEdit one letter at a time. Each letter goes out only while TextEdit is frontmost with keyboard focus; a `typing-stopped` step records where it stopped otherwise. The case checks that every letter went out and landed in TextEdit, that no `became_key` was logged between the relaunch and the first open, that TextEdit kept the menu bar, and that the first shortcut open after the launch is key.

## Gotchas

- Another app holding ⌃⌥⌘H (another Hotbar build, S1 or S2) swallows the press. `doctor` lists `app.hotbar*` processes.
- A2's TSV check (`typed`) exists only in the stand-in.
- A shortcut open never makes Hotbar frontmost (`app_active` is only the key-panel reading below), so its close logs no `hand_back` (A1 to A4 in run 48336257635). Locate… is the exception. It activates Hotbar, so the next close of that shelf logs `hand_back` ([Filling pages](./filling.md)).
- Builds before M5 make the off-screen panel key for about 0.4 s at launch, so A11 fails on them by design: letters typed then reach the hidden panel, or the focus check stops the typing.
- The baseline page reset can add a ⌥⌘1 `show` and `hide` pair to the log just before a case.
- `app_active` is true whenever the non-activating panel is key, in both the real app and the stand-in, while TextEdit keeps the menu bar. It is recorded as a note, not a pass condition. "No focus theft" means the front app and the menu bar.
- The real app logs `show` before `makeKey`, so `panel_key` is false on the show line and true on `became_key` about 2 ms later. Read the open state, never the show line, for key or active state.
- Inside `hd run`, typing refuses unless the latest state-log line shows the shelf visible and key, this run's TextEdit is frontmost with keyboard focus, or Hotbar's open panel (Locate…) holds focus while Hotbar is frontmost. Esc refuses unless the shelf is visible and key. The standalone `hd type` and `hd key` have no such guard, so check focus yourself before using them.
- Nothing registers while Settings › Shortcuts › Global shortcuts is off, while a recorder listens, or when the library has no toggle (a first run, or after Skip or Delete). While onboarding sits on its Shortcut step with the recorder idle, the toggle logs `onboarding_trial` `works` and opens no shelf ([Onboarding](./onboarding.md)). A combination another app holds exclusively is skipped and named in the `reason` of the `hotkeys` line, a faster check than `doctor`. One another app holds the usual, non-exclusive way registers anyway and both apps get the press ([Another app's capture](./capture.md)).
- Since M5 a letter on the open shelf starts a search, so A2's `q` also logs `search` with reason `q`.
