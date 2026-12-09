# Settings

The shelf's gear, or ⌘, while Hotbar is the menu-bar app, opens the Settings window and brings Hotbar to the front. The gear closes the shelf first. General sets Open at login, Opacity, Placement (Dock icon, Screen centre or Free, with Alignment only for Dock icon), the Dock icon's colourway and Feedback's Send…. Pages edits each page, and Shortcuts holds Global shortcuts, the Show shelf recorder and Launch with 1–9. Every change saves to the library at once, and the shelf's next open follows it. A click on a recorder listens for a combination with Hotbar's own hotkeys off: a taken one shows its line ("Used by Fixture") and keeps listening, and an available one becomes the shortcut. Closing the window leaves the shelf alone.

## Sub-features

- `K1` opens Settings from the gear, changes Opacity and Placement, and the next open is centred on the screen.
- `K2` opens Settings with ⌘, after a Dock click made Hotbar the menu-bar app.
- `K3` records a new Show shelf shortcut: ⌥⌘1 shows its verdict line, ⌃⌥⌘J takes, ⌃⌥⌘H stops working and ⌃⌥⌘J opens the shelf.

## How to get to it (user POV)

- Open the shelf and click the gear in its header, or press ⌘, (Hotbar › Settings…) while Hotbar is in front.

## Driving it with hotbar-drive

Preconditions:

- Baseline. K1 and K3 relaunch on their own copy of the fixture (`libraries/K1/`, `libraries/K3/`), because Settings writes the library, and every K case relaunches on the fixture when it ends, so the cases after it get the legacy toggle, the Dock placement and the default opacity back.

- **Gear, Opacity, Placement.** Run `run K1`. It opens with the shortcut and clicks the AX button named Settings inside the shelf. The log gains `settings_opened` reason `gear` and a `hide`, and the shelf's window leaves the screen within 1 s; the Settings window (the AX window with the General, Pages and Shortcuts tabs) sits on screen at its AX frame and Hotbar is frontmost. AX lists the Opacity slider, the Placement segments (Dock icon, Screen centre, Free), the Alignment segments (Left, Centre, Right) and Send feedback. A click 80% along the slider logs one `setting_changed` `opacity=<value>` away from 0.6, then `saved`, and `settings.opacity` in the library file matches. A click on the middle of the Placement control (Screen centre) logs `setting_changed` `placement=screen_centre`, the file's `settings.placement.kind` is `screenCentre`, and the Alignment segments and label leave the AX tree. The window's close button logs `settings_closed` and the window goes. The next shortcut open is centred on the visible frame of its screen, within 1 pt.
- **⌘,.** Run `run K2`. A real Dock click opens the shelf and Hotbar takes the menu bar; ⌘, then logs `settings_opened` reason `menu` and the window appears. Whether the shelf closed is a note.
- **Recorder.** Run `run K3`. From Settings › Shortcuts the Show shelf pill (AX button labelled Show shelf) reads ⌃⌥⌘H. A click logs `hotkeys` with index 0 and the pill's AX value reads Recording. ⌥⌘1 logs `shortcut_recorded` reason `hotbar` path `⌥⌘1` with no page, opens nothing, and the value reads `Recording, ⌥⌘1, Used by Fixture`. ⌃⌥⌘J logs `shortcut_recorded` `available`, `hotkeys` with index 4 (three pages and the toggle) and no failures, and `saved`; the file's `toggleShortcut` is key code 38 with modifiers 13 and the pill reads ⌃⌥⌘J. After Settings closes and a click puts TextEdit in front, ⌃⌥⌘H logs no `trigger` within 1 s and leaves TextEdit's text alone, and ⌃⌥⌘J opens the shelf with TextEdit keeping the menu bar.

## Gotchas

- Opacity has app-log and file evidence only. Nothing reads the tint's alpha from pixels.
- The Placement control draws its own segments and gives VoiceOver a segmented picker in their place. The picker's group has no name in AX (run 48408407899 saw only its radio buttons), so K1 finds the control as the union of its three radio buttons and clicks its middle, where Screen centre sits, rather than the picker's segment frame.
- The gear closes the shelf and builds Settings in the same run-loop turn, so the window server drops the shelf's window only when that turn ends. On a first open that took over 0.1 s on the runner (run 48408407899), so the gear allows 1 s for the window to go and records how long it took.
- Recording keys go out only while Hotbar is frontmost with keyboard focus (`panelKey`). If the click didn't start recording, ⌥⌘1 reaches Carbon and opens page 1, which the `trigger` check catches.
- ⌃⌥⌘J must be free on the Mac. On one where another app holds it the verdict is `other_app` and K3 fails at that check.
- Open at login is never touched: it changes a system setting outside the run's snapshot.
