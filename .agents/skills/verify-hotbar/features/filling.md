# Filling pages

People fill and arrange their own pages. An app dragged in from Finder lands in the cell it's dropped on, and pressing ⌃⌥⌘H or a page shortcut mid-drag opens the shelf to drop on. A press that moves more than 5 pt lifts an icon instead of launching it. Dropped on another cell it moves there. Held for half a second on the band under the header, the bottom band or a page dot, it turns the page first. Let go off the shelf, it leaves that page and never the Mac. A drop the page can't take (full, already there, or a library from a newer Hotbar) is refused with a label above the cell. An app that's no longer where the library says shows a dimmed tile with a ?. Clicking it opens a popover with Use (when exactly one other copy exists), Locate… and Remove instead of launching. An unreadable library is set aside and its backup loaded, with a notice strip above the header. Every edit is saved at once.

## Sub-features

- `J1` an app dragged in from Finder, with ⌥⌘2 pressed mid-drag, lands in the cell it's dropped on, and the copy stays in Finder.
- `J2` a drop is refused when the same copy is already on the page or the page is full, and the file doesn't change.
- `J3` an icon dragged to another cell of its page moves there, and nothing launches.
- `J4` holding a drag on the band under the header or on a page dot turns the page and the icon drops there. Page 1's dot leads to a full page, which refuses it.
- `J5` an icon dragged off the shelf leaves that page only, and the app stays on disk.
- `J6` missing tiles: Use relinks to the one other copy, Remove takes the tile off, Locate… relinks through the open panel, and nothing launches.
- `J7` an unreadable library is set aside and its backup restored with a notice, and a newer Hotbar's library opens read-only.

## How to get to it (user POV)

- Drag an app from Finder and press ⌃⌥⌘H or ⌥⌘N before letting go, or drag it onto a shelf that's already open.
- Press an icon and move the pointer. Rest on the band under the header, the bottom band or a page dot to turn the page. Let go on a cell, or anywhere off the shelf to take the app off the page.
- Click a dimmed tile with a ?.
- Start Hotbar with a library file it can't read, or one a newer Hotbar wrote.

## Driving it with hotbar-drive

Preconditions:

- The real app's Debug build. The stand-in has no drag and drop and no library file, so every J case reports blocked there.
- Each case relaunches the app on its own library in `<evidence>/libraries/<case>/library.json`, where the app also writes its backup and sets aside any file it can't read. Afterwards it relaunches on a fresh copy of the three-page fixture (*Relaunching on a library* in SKILL.md), so the cases run in any order. J1 to J5 start from the fixture of [Page and icons](./icons.md). J2 and J4 need its page 1 full (24 apps), and J1 needs four apps on page 2.
- J1 and J2 need `/System/Applications/Chess.app`. Each copies it with `cp -R` into a fresh folder, `~/Library/Caches/hotbar-drive/finder/<case>-<time>/`, and opens that folder in its own Finder window at the main display's top-left, 440 × 260. The case closes the window and deletes the folder at the end.
- J6 needs `/Applications/Calculator.app` absent and exactly one other copy of `com.apple.calculator` that LaunchServices lists (`urlsForApplications`) and that exists, `/System/Applications/Calculator.app` on the runner. Otherwise it reports blocked with the list.

- **Drag in.** Run `.agents/skills/verify-hotbar/scripts/hd run J1`. It presses Chess in the Finder window (found by name in Finder's AX tree, else 60 pt in and 50 pt down the content area), drags 30 pt, presses ⌥⌘2 with the button down, glides onto page 2's cell 3, rests 0.4 s and lets go. The log gains `show` with trigger `page_shortcut` on `fixture-2`, `drag_entered` with Chess on `fixture-2`, `add` with Chess, `fixture-2`, index 3 and the copy's path, `drag_ended` `dropped` and `saved`. The library file holds the copy at index 3 of `fixture-2` and nothing else changed. The copy is still in its folder, and the shelf stays open.
- **Refused drops.** Run `run J2`. The library already holds the copy at index 3 of `fixture-2`. The same Finder drag with ⌥⌘2, resting on cell 5, logs `refused` `duplicate` on `fixture-2`. Letting go logs `drag_ended` `refused` and no `add`. ⌥⌘2 closes the shelf, then the drag again with ⌥⌘1 logs `refused` `full` on `fixture`, then the same ending. The library file keeps the bytes the case wrote throughout.
- **Reorder.** Run `run J3`. ⌥⌘3 opens on `fixture-3`. A press on cell 0 and 12 pt of drag log `drag_began` with Audio MIDI Setup, `fixture-3`, index 0. Letting go on cell 2 logs `move` (page `fixture-3`, from `fixture-3`, index 2), `drag_ended` `dropped` and `saved`, and no `launch`. The file's `fixture-3` starts Disk Utility, ColorSync Utility, Audio MIDI Setup.
- **Across pages.** Run `run J4`. From `fixture-3`'s cell 0 the drag hops in one step to the band under the header (66 pt below the top, mid-width) and holds. The log gains `page` with reason `drag` on `fixture-2` at least 400 ms later. Letting go on cell 1 logs `move` to `fixture-2` from `fixture-3` at index 1, with exactly one page turn. Then the same app from `fixture-2`'s cell 1 glides to page 3's dot and holds, which turns to `fixture-3`, and a drop on cell 2 moves it back at index 2. Last, `fixture-3`'s cell 0 holds on page 1's dot, which turns to `fixture`. Resting on cell 5 logs `refused` `full`, and letting go logs `drag_ended` `refused`, no `move` and no `saved`. The file keeps its bytes.
- **Drag out.** Run `run J5`. `fixture-3`'s cell 0 is let go 60 pt left of the shelf at its row, over this run's TextEdit (60 pt below the shelf when the left point is off-screen). The log gains `remove` (Audio MIDI Setup, `fixture-3`, index 0, reason `drag_out`), `drag_ended` `removed` and `saved`. The file lacks it on `fixture-3`, with the other pages unchanged. Its .app is still on disk, and the shelf stays open. A note says whether TextEdit's text changed under the drop.
- **Missing apps.** Run `run J6`. The library is one page, `missing`: Calculator at `/Applications/Calculator.app`, `app.hotbar.fixture.gone` at `/Applications/Gone.app`, `app.hotbar.fixture.gone-too` at `/Applications/Gone Too.app`, then Notes. At launch the log gains three `missing` lines: index 0 reason `use`, then 1 and 2 reason `locate`. After ⌃⌥⌘H, a click on cell 0 logs `popover_opened` reason `use` and no `launch`. AX shows "Calculator moved" and the buttons "Use /System/Applications/Calculator.app", "Locate…" and "Remove". A real click on Use logs `relink` (`com.apple.calculator`, page `missing`, the new path, reason `use`) and `saved`, and no Calculator process starts. Cell 2 then reads "Gone Too is missing" with no Use, and Remove logs `remove` index 2 reason `remove`. Cell 1's Locate… brings Hotbar to the front with the open panel "Locate Gone". There ⌘⇧G, the typed path `/System/Applications/Chess.app`, Return and Return log `relink` (`com.apple.Chess`, reason `locate`). After each edit the file matches.
- **Recovery.** Run `run J7`. `library.json` holds garbage and `library.backup.json` one page, "Backup" (`backup`), with Notes, Calendar and Reminders. At launch the log gains `notice` reason `restored`, and the folder keeps the garbage as `library-unreadable-<yyyyMMdd-HHmmss>.json`. ⌃⌥⌘H opens on `backup` 56 pt taller than the page needs (256 pt for one row). A real click on the strip's AX button "Close" logs `notice_closed`, and the shelf's window shrinks by 56 pt at once. After Esc, the next ⌃⌥⌘H opens 56 pt shorter. A reorder from cell 0 to cell 2 then logs `move` and `saved`, and `library.json` exists again and decodes with the new order. Then a relaunch on `{"schema": 99, ...}` logs `notice` reason `read_only`. The same reorder, with cells 56 pt lower under the strip, logs `refused` `read_only`, `drag_ended` `refused`, no `move` and no `saved`, and the file keeps the bytes the case wrote.

## Gotchas

- A drag is real mouse input. `hd` presses, posts `leftMouseDragged` steps of 10 ms each (about 50 ms on the runner) and rests with no events, so the app's dragging session sends its periodic updates. Keys pressed with the button down go out as usual. Every drop point passes the click rule before the glide, while nothing rides under the pointer there.
- The icon drag starts at the second 4 pt step of a pick-up, past the 5 pt threshold. The app reads the cell under the pointer, not under the lifted icon.
- A held band keeps turning a page every half second. After the band turn, J4 leaves in one step at once, and `holdForTurn` takes no screenshot or AX reading before that.
- The shelf's own drag offers nothing outside Hotbar (an empty operation mask), so letting go over TextEdit changes nothing there.
- A page shortcut opens the shelf without activating Hotbar, so Finder stays frontmost through J1 and J2. ⌥⌘N while Finder's drag runs still reaches Hotbar, because page shortcuts are global hot keys.
- The copy lives under `~/Library/Caches`, a path with no symlink. A copy under `/var/folders` would reach the app as `/private/var/...`, and the path checks would compare two spellings.
- Locate… activates Hotbar, and its open panel is in-process because Hotbar isn't sandboxed. ⌘⇧G, typing and Return go to it only while Hotbar is frontmost and holds keyboard focus.
- A relaunch starts on page 1 with no Dock anchor in memory, so the shortcut opens over the Dock's midpoint.
