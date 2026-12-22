# File Tray

Drag one file from Finder and open the shelf with its shortcut. Move across the grid and release in the tray. Or drop the file on Hotbar's Dock icon, which opens the shelf with the file in the tray. An automatic dismissal, or opening an app from the shelf, leaves a movable file card. Drag the file to another folder or app to copy it. The original stays in place.

## Sub-features

- `TrayFileTests` covers local files, identity, metadata, collisions and receipt verification.
- `TrayTransferTests` covers dismissal, cancellation, callback order, expiry and confirmation.
- `TrayLayoutTests` covers the file position across dismissal, releases near the Dock, and reattaching while a button is down.
- `T1` with Click away, drops a used file in the tray with the shelf already open, with the shelf opened mid-drag and after +. A click then leaves the card, and dragging from the card gives an exact copy.
- `T2` with Pointer leaves, makes the same three drops. The shelf stays until the pointer goes, and the card stays.
- `T3` holds a file, then checks the row and the card on another desktop and over a full-screen app.
- `T4` measures whether a file dragged from `~/Library/Messages` can be held. The answer is a note, not a pass condition. It runs only on the hosted Mac.
- `T5` drops a held file on a stand-in's four receivers: files only, promises only, either kind, and a WebKit page's upload field and drop zone. Each must get one file with the right name and text. Then Esc cancels a drag, and a drop on the Trash leaves the original alone.
- `T6` makes the same page drops in Chrome, then drags an image from the page into the tray, which Chrome makes at the drop. Slack runs on Chromium, so this is the nearest check to it.
- `T7` drops files on the Dock icon with the shelf closed, open and not running, over a held file, then a folder and two files at once.
- `T8` drags in a file its app makes only at the drop, as Mail does, then drops it on the files-only receiver.
- `T9` drops a file on the Dock icon, switches desktops and drags it out at once. Then an app opened from the shelf leaves the card, and Esc puts it away.
- A1, A3, A4, A5 and K7 exercise ordinary shelf and Companion behavior. They do not prove Finder transfers.

## How to get to it (user POV)

1. Start with a small local file and a different, empty folder in one Finder window. Press the configured toggle while dragging. If Finder is paired with a page, expect that page. Release in **Drop in Tray**.
2. With **Click away**, click the folder once and press Command-Down. Finder should enter the folder, which should still be empty. With **Pointer leaves**, expect the compact card after leaving both windows. With **Click Hotbar**, expect the attached row to stay put.
3. Move the card by its grip. Drag from the icon and press Escape. Check that the source remains, the folder stays empty, and the card remains available.
4. Click **Hide** and reopen the shelf. Check that the same item returns. Drag its name into the new folder. Verify a distinct, byte-identical copy and unchanged source. The card should disappear only on confirmed success.
5. **Clear** forgets the reference. It never deletes a file. An explicit shelf dismissal hides the reference until the shelf reopens.

## Driving it with hotbar-drive

Use a disposable hosted Mac and generated fixtures only. Run the baseline cases with `hd run A1 A3 A4 A5 K7 --immediate` after launch and doctor.

- **Drops, both ways of closing.** Run `run T1 T2`. The sample carries `com.apple.macl`, an unknown attribute, quarantine and a download source, as a used file does. Never drop a clean fixture: files without those attributes hid the 1.0.3 bug that made most real files Unavailable. Each drag crosses the shelf, goes back to Finder, returns and ends in the tray, with no `hide` line. The tray's AX text must be the file's name, not Unavailable.
- **Out again.** T1 clicks in Finder (`hide` `outside_click`), then drags the card's icon onto the folder Out. The copy must have the same bytes, quarantine and download source, and no unknown attribute. The original must not change, and the card must go.
- **Desktops.** Run `run T3`. The tray's window must be in CGWindowList, which lists only what is on screen here, with no Space switch.
- **Messages.** Run `run T4` and read its note.
- **Other apps.** Run `run T5 T6 T8`. `hotbar-drive drop-stand-in` runs as its own process and writes each drop to `stand-ins/<case>-drops.jsonl`. An `entered` line lists the types the drag carried. Chrome's page reports through its window title.
- **The Dock icon.** Run `run T7 T9`. The drop must log `show` with trigger `dock`. T7 also asks LaunchServices which apps open the file, and Hotbar must not be one.

For a manual transfer check, require evidence of Finder focus and the same window, a real first-click folder change, the provider's destination and callback order, and independent checks of both files. Never confirm Replace. Stop on a prompt or a destination mismatch.

## Gotchas

- No shortcut is registered in mouse-only mode. A Dock preopen works with **Click Hotbar**, but an outside press can close an auto-dismissing shelf before pickup.
- Check English and Brazilian Portuguese, especially **Arraste para copiar**, **Ocultar**, and **Limpar**. Check long names, both Finder appearances and the solid card under Reduce Transparency.
- Drop near each end of the tray and in the middle. The file and name should stay put as the shelf disappears. The hint and **Clear** sit on the side away from the drop. Try grabbing the file again as the grip appears. The grip moves the card. The name and icon drag a copy. Reduce Motion should leave the grip still.
- Press the file, reopen the shelf by shortcut without releasing, and move one point. The window moving should not start a drag. Move more than five points and check that the drag starts at the pointer. Cancel, then drag again without waiting for a return animation.
- A drag out carries a promise and the file's own URL on one pasteboard item. Finder and Mail can take the promise, which writes a checked copy. Slack and browsers read only the URL. No app says which one it used, so a drop that never asks for the promise empties the tray after a second.
- `Hotbar-Info.plist` declares every file with handler rank None. That's what lets the Dock icon take a file, and it keeps Hotbar out of **Open With**. A beep means a file was left out: one is already held, or several were dropped and only the first went in. macOS hands those over one at a time.
- A promised file is made in Hotbar's temporary folder. It stays there after the drop, because an app may read it late, and goes when the tray is next used after a relaunch.
- Only ordinary files up to 16 MiB qualify. Links, packages, files with an executable bit and Dropbox, OneDrive or Google Drive folders do not. Extended attributes never decide it: a copy keeps the ones Hotbar knows when macOS allows it, must keep quarantine, and drops the rest.
- An iCloud file qualifies once its contents are on the Mac, and a copy can go into an iCloud folder. A file that isn't downloaded stays Unavailable, and checking it never starts a download. The hosted Mac has no iCloud account, so check a real one by hand.
- macOS keeps Mail's and Messages' folders closed to other apps. Hotbar passes through them without listing them, and macOS decides whether the drop lets it read the file. Check both by hand. If completion is uncertain, check the destination before clearing. A held reference lasts only for the running session.
