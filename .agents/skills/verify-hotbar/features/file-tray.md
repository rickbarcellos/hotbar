# File Tray

Drag files or folders from Finder and open the shelf with its shortcut. Let go anywhere on the shelf or in the tray beside it. Both light up in the page's color while files are over either. Or drop them on Hotbar's Dock icon, which opens the shelf with the files in the tray, or adds them to the card when that's on screen. A file that's already in isn't added twice.

One file shows its icon and name. Several show as a pile with a count. The chevron, or a click on the pile, opens the list of names over or under it. An automatic dismissal, or opening an app from the shelf, leaves a movable card with the same files. Drag the pile to another folder or app to copy every file, or a name from the list to copy one. Hotbar hands over the originals' addresses, copy only, and Finder or the app does the rest. What was dropped leaves the tray, the rest stays, and the originals stay in place. **Open File Tray** in the Dock icon's menu shows an empty card that stays until it's filled or hidden. While a card is on screen, that menu item reads **Hide File Tray**.

## Sub-features

- `TrayFileTests` covers what a held file can be: any size, a folder, runnable, locked, hidden or in a folder of any name. A moved or deleted one is missing until it's back, and one whose contents are only online isn't ready.
- `TrayContentsTests` covers several files: each is in once, a moved one stops counting as ready, a promised one keeps its place, and one that was removed doesn't come back.
- `TrayListTests` covers where the list opens and where each name and × is.
- `TrayInboxTests` covers how long a promised file stays: a day, also across a relaunch.
- `TrayLayoutTests` covers which dismissals leave the card, the file position across dismissal, releases near the Dock, and reattaching while a button is down.
- `T1` with Click away, drops a used file in the tray with the shelf already open, with the shelf opened mid-drag and after +. A click then leaves the card, and dragging from the card to a Finder folder gives a copy with the same contents and attributes.
- `T2` with Pointer leaves, makes the same three drops. The shelf stays until the pointer goes, and the card stays.
- `T3` holds a file, then checks the row and the card on another desktop and over a full-screen app.
- `T4` measures whether a file dragged from `~/Library/Messages` can be held. The answer is a note, not a pass condition. It runs only on the hosted Mac.
- `T5` drops a held file on a stand-in's receivers: one for files only, one for files and promises, and a WebKit page's upload field and drop zone. Each must get one file with the right name and text. Then Esc cancels a drag, and a drop on the Trash leaves the original alone.
- `T6` makes the same page drops in Chrome, then drags an image from the page into the tray and back, and once more into Finder. Chrome makes the image's file only at the drop, as Mail does with an attachment, and it must outlive the drop and a relaunch. Slack runs on Chromium, so this is the nearest check to it.
- `T7` drops files on the Dock icon with the shelf closed, open and not running, beside a held file, then a folder, two files at once and an app, which stays out. Files let go there from the tray stay in it.
- `T8` drops a file on the Dock icon, switches desktops and drags it out at once. Then an app opened from the shelf leaves the card, and Esc puts it away.
- `T9` drops a file and a folder on a Finder folder. It answers Finder's question about a name that's already there with Stop, Keep Both and three times Replace, each in a folder Finder hasn't seen yet, repeats the drop with Command, Option and both held, presses Esc mid-drag, and drops on the Dock's Downloads folder. The original must stay the same file, by its number, time and contents.
- `T10` does the same with a 1 GB file, and with a disk image as source and destination, also read-only. Command moves a file between disks in a drag from Finder, so it's held here too.
- `T11` takes a file from Desktop, Documents, Downloads, a disk image and another app's folder to Finder and to TextEdit, which is sandboxed as Mail and Messages are. Then it reads macOS's privacy log, which must show no question for Hotbar. GitHub's Mac lets even an app that lists Desktop through without asking, so check this by hand on a Mac that has never run this build.
- `T12` moves a held file away, deletes one and ejects the disk of another. The tray must say **Not found** and start no drag, and take the file again once it's back. A locked, runnable file goes through.
- `T13` lets a file go on an app's icon, an empty cell, the header, the bottom edge, the open search field and a search result. The tray must hold it each time, and no app may open. The shelf's edge lights up only while the file is over it. Esc, or a drop back in Finder, puts nothing in.
- `T14` drops three files and a folder at once, drops two of them again, presses Esc on the way out, and drops the pile in Finder and in an app. Then it moves one away: the tray must say **3 of 4 ready**, hand over the three, and keep the fourth as **Not found**.
- `T15` opens the list, drags one name to Finder, and takes two out with ×. The rest must stay, and the list closes at the last one.
- `T16` picks **Open File Tray** in the Dock menu, clicks around in Finder, fills the card from Finder and the Dock icon with the shelf closed, hides it, brings it back, and drags the pile from it. Then an app and a file dropped together go on the page and in the tray.
- `T17` drags from an app that makes its files at the drop, as Mail does. Three go in at once and out to Finder. One it can't make must say **Unavailable**. Two under one name, then another drop, must leave Hotbar running. What macOS does with the repeated name is a note.
- `T18` lets a file go on the Dock icon within a second of getting there, about 0.3 s and 0.8 s after, with the shelf closed and open. The tray must hold it and the original must stay the same file. The case notes each measured time.
- After every copy, T9 to T12 and T14 to T16 read any alert Finder has up. One fails the case.
- T9 to T12 make files outside hotbar-drive's own folder or mount disks, so they run only on the hosted Mac.
- A1, A3, A4, A5 and K7 exercise ordinary shelf and Companion behavior. They do not prove Finder transfers.

## How to get to it (user POV)

1. Start with a small local file and a different, empty folder in one Finder window. Press the configured toggle while dragging. If Finder is paired with a page, expect that page. Release in **Drop in Tray** or anywhere on the shelf.
2. With **Click away**, click the folder once and press Command-Down. Finder should enter the folder, which should still be empty. With **Pointer leaves**, expect the compact card after leaving both windows. With **Click Hotbar**, expect the attached row to stay put.
3. Move the card by its grip. Drag from the icon and press Escape. Check that the source remains, the folder stays empty, and the card remains available.
4. Click **Hide** and reopen the shelf. Check that the same item returns. Drag its name into the new folder. Verify a distinct, byte-identical copy and unchanged source. The card goes as soon as Finder takes the drop. A large file then copies with Finder's own progress.
5. **Clear** and × forget the reference. They never delete a file. An explicit shelf dismissal hides the tray until the shelf reopens or **Open File Tray** is picked.
6. Drop more than seven files and open the list on the card. Check that it scrolls, that × shows on the line under the pointer, and that a long name keeps its ending.

## Driving it with hotbar-drive

Use a disposable hosted Mac and generated fixtures only. Run the baseline cases with `hd run A1 A3 A4 A5 K7 --immediate` after launch and doctor.

- **Drops, both ways of closing.** Run `run T1 T2`. The sample carries `com.apple.macl`, an unknown attribute, quarantine and a download source, as a used file does. Never drop a clean fixture: files without those attributes hid the 1.0.3 bug that made most real files Unavailable. Each drag crosses the shelf, goes back to Finder, returns and ends in the tray, with no `hide` line. The tray's AX text must be the file's name, not Unavailable.
- **Out again.** T1 clicks in Finder (`hide` `outside_click`), then drags the card's icon onto the folder Out. The copy must have the same bytes, quarantine, download source and unknown attribute. The original must not change, and the card must go.
- **Several files.** Run `run T14 T15 T16 T17`. They select in Finder with Command-clicks and read the tray's texts and buttons through Accessibility.
- **Anywhere on the shelf.** Run `run T13`. It reads the shelf's edge from a screenshot, so it needs Screen Recording. J1 and J2 must still pass: an app goes on the page, never in the tray.
- **Desktops.** Run `run T3`. The tray's window must be in CGWindowList, which lists only what is on screen here, with no Space switch.
- **Finder, disks and privacy.** Run `run T9 T10 T11 T12`, on the hosted Mac only: they write outside hotbar-drive's folder or mount disks.
- **Messages.** Run `run T4` and read its note.
- **Other apps.** Run `run T5 T6`. `hotbar-drive drop-stand-in` runs as its own process and writes each drop to `stand-ins/<case>-drops.jsonl`. An `entered` line lists the types the drag carried. Chrome's page reports through its window title.
- **The Dock icon.** Run `run T18 T7 T8`. The drop must log `show` with trigger `dock`. T7 also asks LaunchServices which apps open the file, and Hotbar must not be one.

For a manual transfer check, require evidence of Finder focus and the same window, a real first-click folder change, and independent checks of both files. Stop on a question from macOS or a destination mismatch.

## Gotchas

- On macOS 26.7.3 and 27.3, holding a file over a Dock icon opens macOS's window view, and letting go there drops nothing. This is macOS, not Hotbar: on 26.7.3 TextEdit's view opened and lost the drop after a 3 s hold, as Hotbar's did (Hotbar's reads “No Available Windows”), and on 27.3 TextEdit lost it too, after about 1.3 s. Esc closes the view and a quick drop arrives. macOS 27.0.1 on the hosted Mac opened no view at 3 s, so T7 passes there. On 26, T7 and T16 fail at their long hold, T8 starts with the same one, and a view left up blocks the cases after it, so run them last.
- On the hosted Mac (macOS 27.0.1) the Dock can lose a quick drop, rarely, and not only Hotbar's. With the pointer still on the icon, TextEdit's lost 1 of 90 and Hotbar's none of 135 (run 52751029187). With the pointer moving a little until release, all 150 arrived (52742293697). `T18` has lost one of Hotbar's with the shelf open (52739639311). Hotbar logs nothing on such a loss, so `T18` makes the drop once more, and notes it, only when Hotbar was never activated. A drop Hotbar heard of and doesn't hold still fails.
- Finder's Replace can fail with “an item with the name “” already exists” on a file deleted and recreated just before the drag, in plain Finder drags too, which is why T9 uses each folder once. T9 failed once on Replace at d78e257 and passed on main, so rerun a lone Replace failure before reading it as a regression.
- No shortcut is registered in mouse-only mode. A Dock preopen works with **Click Hotbar**, but an outside press can close an auto-dismissing shelf before pickup.
- Check English and Brazilian Portuguese, especially **Arraste para copiar**, **Ocultar**, and **Limpar**. Check long names, both Finder appearances and the solid card under Reduce Transparency.
- Drop near each end of the tray and in the middle. The file and name should stay put as the shelf disappears. The hint and **Clear** sit on the side away from the drop. Try grabbing the file again as the grip appears. The grip moves the card. The name and icon drag a copy. Reduce Motion should leave the grip still.
- Press the file, reopen the shelf by shortcut without releasing, and move one point. The window moving should not start a drag. Move more than five points and check that the drag starts at the pointer. Cancel, then drag again without waiting for a return animation.
- A drag can carry apps and files. On the shelf the apps go on the page and the files in the tray. A beep means one of them was left out, as when the app has no room. An app can't drop on search or filter results, because it needs a page.
- Icons come from the name's file type, never from the file, so there are no previews and nothing is opened.
- macOS gives one answer for a whole drop. If an app takes three files and ignores a folder, all four leave the tray. The search field takes no drops of its own, so a file let go on it goes to the tray, and dragged text does nothing there.
- A drag out carries only the original's file URL, with copy as the one operation, whatever modifier is held. Hotbar can't tell what an app did with it, so the tray empties when the app takes the drop. If a copy then fails, Finder says so and the original is still in place.
- `Hotbar-Info.plist` declares every file and folder with handler rank None. That's what lets the Dock icon take one, and it keeps Hotbar out of **Open With**. An app counts too, so its drop opens the shelf and beeps: apps belong on a page, not in the tray. A beep means it was left out. macOS may hand several files over one at a time.
- A promised file is made in Hotbar's temporary folder. It stays there after the drop, because Finder may still be copying it, and goes when the tray is first used in a run that starts more than a day later.
- Hotbar looks at the item with `lstat` and never opens or lists it. It looks when the item goes in, when the tray appears, when the pointer reaches it and when a drag starts. If macOS won't say, the drag goes ahead, because the other app may be allowed to read it.
- A cloud file or folder that isn't on the Mac says **Online only**, and looking at it never starts a download. A downloaded folder can still hold files that are only online. Copying it makes macOS download those, as a drag from Finder does. The hosted Mac has no cloud account, so check iCloud, Dropbox, OneDrive and Google Drive by hand.
- macOS keeps Mail's and Messages' folders closed to other apps. Hotbar doesn't open them, and macOS decides whether the app a file is dropped on may read it. Check both by hand. A held reference lasts only for the running session.
