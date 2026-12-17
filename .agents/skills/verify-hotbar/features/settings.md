# Settings

The shelf's gear, or ⌘, while Hotbar is the menu-bar app, opens the Settings window and brings Hotbar to the front. The gear closes the shelf first. General sets Open at login, Closes on (Click away, Pointer leaves or Click Hotbar; [Closes on](./closes-on.md)), Opacity, Placement (Dock icon, Screen center or Free, with Alignment only for Dock icon), the Dock icon's colourway and Feedback's Send…. Pages edits each page: + adds "Untitled" with the next free ⌥⌘N and starts renaming it, a double-click renames, a drag reorders, each row has its colourway, and a page's recorder takes a combination. Delete clears it to Record, and a combination another page holds shows "Used by <page>" (the toggle's "Used by Show shelf") with Replace, which moves it here; other refusals read "Add ⌘, ⌥ or ⌃", "Used by <macOS feature>" or "Used by another app". − deletes the selected page, at once when it's empty and after a confirmation when it holds apps, and is off for the last page. Shortcuts holds Global shortcuts, the Show shelf recorder (Record when there is none, as after a skipped onboarding step; Delete clears it as it clears a page's) and Number keys open apps; with Global shortcuts off no hotkey registers and every recorder pill is dimmed and off. Every change saves to the library at once; Opacity, Closes on and number keys apply at once, and Placement on the next open. A click on a recorder listens for a combination with Hotbar's own hotkeys off: a taken one shows its line ("Used by Fixture") and keeps listening, and an available one becomes the shortcut. Closing the window leaves the shelf alone.

## Sub-features

- `K1` opens Settings from the gear, changes Opacity and Placement, and the next open is centred on the screen.
- `K2` opens Settings with ⌘, after a Dock click made Hotbar the menu-bar app.
- `K3` records a new Show shelf shortcut: ⌥⌘1 shows its verdict line, ⌃⌥⌘J takes, ⌃⌥⌘H stops working and ⌃⌥⌘J opens the shelf.
- `K4` clears Second's shortcut with Delete in its recorder: the pill reads Record and ⌥⌘2 opens nothing (Paper 20d, left).
- `K5` gives Second ⌥⌘1 with Replace: the recorder shows Used by Fixture and Replace, and Replace moves the shortcut, leaving Fixture on Record (20d, right).
- `K6` deletes a page with apps: − asks Delete “Third”? with Its apps stay on your Mac.; Cancel keeps the page and Delete removes it (20b, right).
- `K7` pairs TextEdit with Second in Pages. Show shelf opens Second while TextEdit is in front, even after a relaunch. A page shortcut still opens its own page.

## How to get to it (user POV)

- Open the shelf and click the gear in its header, or press ⌘, (Hotbar › Settings…) while Hotbar is in front.

## Driving it with hotbar-drive

Preconditions:

- Baseline. K1 and K3 to K6 relaunch on their own copy of the fixture (`libraries/K1/` and so on), because Settings writes the library, and every K case relaunches on the fixture when it ends, so the cases after it get the legacy toggle, the Dock placement and the default opacity back.

- **Gear, Opacity, Placement.** Run `run K1`. It opens with the shortcut and clicks the AX button named Settings inside the shelf. The log gains `settings_opened` reason `gear` and a `hide`, and the shelf's window leaves the screen within 1 s; the Settings window (the AX window with the General, Pages and Shortcuts tabs) sits on screen at its AX frame and Hotbar is frontmost. AX lists the Opacity slider, the Placement segments (Dock icon, Screen center, Free), the Alignment segments (Left, Center, Right) and Send feedback. A click 80% along the slider logs one `setting_changed` `opacity=<value>` away from 0.6, then `saved`, and `settings.opacity` in the library file matches. A click on the middle of the Placement control (Screen center) logs `setting_changed` `placement=screen_centre`, the file's `settings.placement.kind` is `screenCentre`, and the Alignment segments and label leave the AX tree. The window's close button logs `settings_closed` and the window goes. The next shortcut open is centred on the visible frame of its screen, within 1 pt.
- **⌘,.** Run `run K2`. A real Dock click opens the shelf and Hotbar takes the menu bar; ⌘, then logs `settings_opened` reason `menu` and the window appears. Whether the shelf closed is a note.
- **Recorder.** Run `run K3`. From Settings › Shortcuts the Show shelf pill (AX button labelled Show shelf) reads ⌃⌥⌘H. A click logs `hotkeys` with index 0 and the pill's AX value reads Recording. ⌥⌘1 logs `shortcut_recorded` reason `hotbar` path `⌥⌘1` with no page, opens nothing, and the value reads `Recording, ⌥⌘1, Used by Fixture`. ⌃⌥⌘J logs `shortcut_recorded` `available`, `hotkeys` with index 4 (three pages and the toggle) and no failures, and `saved`; the file's `toggleShortcut` is key code 38 with modifiers 13 and the pill reads ⌃⌥⌘J. After Settings closes and a click puts TextEdit in front, ⌃⌥⌘H logs no `trigger` within 1 s and leaves TextEdit's text alone, and ⌃⌥⌘J opens the shelf with TextEdit keeping the menu bar.

- **Clear.** Run `run K4`. On Settings › Pages the pill of Second (AX button `Second shortcut`) reads ⌥⌘2, the shortcut a schema 1 fixture keeps by position. A click logs `hotkeys` index 0 and the value reads Recording. Delete logs no `shortcut_recorded`, then `hotkeys` index 3 (Fixture, Third and the toggle) with no failures and `saved`; the file's second page has no `shortcut` and the pill reads Record. After Settings closes and TextEdit is in front, ⌥⌘2 logs no `trigger` within 1 s, and ⌥⌘1 still opens Fixture (`show` `page_shortcut`) and closes it again.
- **Replace.** Run `run K5`. Second's recorder records ⌥⌘1: `shortcut_recorded` `hotbar` path ⌥⌘1 page `fixture-2`, the value reads `Recording, ⌥⌘1, Used by Fixture` and an AX button Replace shows. Replace logs no line of its own, then `hotkeys` index 3 with no failures and `saved`; the file's first page has no `shortcut` and its second has key code 18 with modifiers 5. Second's pill reads ⌥⌘1, Fixture's reads Record and Replace is gone. With Settings closed and TextEdit in front, ⌥⌘1 opens Second.
- **Delete a page.** Run `run K6`. A click on Third's row turns − (AX button Remove page) on, and − puts up the confirmation (found in any of Hotbar's AX windows, Settings' own sheet included) with `Delete “Third”?`, `Its apps stay on your Mac.`, Cancel and Delete. Cancel takes it down with no `setting_changed` `page_removed` and three pages in the file. Asked again, Delete logs `setting_changed` `page_removed` page `fixture-3`, `hotkeys` index 3 and `saved`; the file holds Fixture and Second only and Third's row is gone.

## Gotchas

- Opacity has app-log and file evidence only. Nothing reads the tint's alpha from pixels.
- The Placement control draws its own segments and gives VoiceOver a segmented picker in their place. The picker's group has no name in AX (run 48408407899 saw only its radio buttons), so K1 finds the control as the union of its three radio buttons and clicks its middle, where Screen center sits, rather than the picker's segment frame.
- The gear closes the shelf and builds Settings in the same run-loop turn, so the window server drops the shelf's window only when that turn ends. On a first open that took over 0.1 s on the runner (run 48408407899), so the gear allows 1 s for the window to go and records how long it took.
- Recording keys go out only while Hotbar is frontmost with keyboard focus (`panelKey`). If the click didn't start recording, ⌥⌘1 reaches Carbon and opens page 1, which the `trigger` check catches.
- A pill with no shortcut draws Record and reads Record to AX (None before 20cab69). K4 and K5 accept either.
- ⌃⌥⌘J must be free on the Mac. On one where another app holds it the verdict is `other_app` and K3 fails at that check.
- Open at login is never touched: it changes a system setting outside the run's snapshot.
- Pair App lists the apps in the Applications folders and `/System/Library/CoreServices/Applications`, plus Finder. K7 pairs TextEdit only. To check Finder, pair it by hand, put a Finder window in front and press Show shelf.
- With the Dock on a side, Alignment reads Top, Center and Bottom. K1 looks for Left, Center and Right, so it fails on a side-Dock Mac; the runner and the fixture keep a bottom Dock.
