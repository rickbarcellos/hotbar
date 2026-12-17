# File Tray

Drag one file from Finder and open the shelf with its shortcut. Move across the grid and release in the tray. An automatic dismissal leaves a movable file card. Drag the file to another folder to copy it. The original stays in place.

## Sub-features

- `TrayFileTests` covers local files, identity, metadata, collisions and receipt verification.
- `TrayTransferTests` covers dismissal, cancellation, callback order, expiry and confirmation.
- `TrayLayoutTests` covers the file position across dismissal, releases near the Dock, and reattaching while a button is down.
- A1, A3, A4, A5 and K7 exercise ordinary shelf and Companion behavior. They do not prove Finder transfers.

## How to get to it (user POV)

1. Start with a small local file and a different, empty folder in one Finder window. Press the configured toggle while dragging. If Finder is paired with a page, expect that page. Release in **Drop in Tray**.
2. With **Click away**, click the folder once and press Command-Down. Finder should enter the folder, which should still be empty. With **Pointer leaves**, expect the compact card after leaving both windows. With **Click Hotbar**, expect the attached row to stay put.
3. Move the card by its grip. Drag from the icon and press Escape. Check that the source remains, the folder stays empty, and the card remains available.
4. Click **Hide** and reopen the shelf. Check that the same item returns. Drag its name into the new folder. Verify a distinct, byte-identical copy and unchanged source. The card should disappear only on confirmed success.
5. **Clear** forgets the reference. It never deletes a file. An explicit shelf dismissal hides the reference until the shelf reopens.

## Driving it with hotbar-drive

Use a disposable hosted Mac and generated fixtures only. Run the baseline cases with `hd run A1 A3 A4 A5 K7 --immediate` after launch and doctor. Check the transfer separately. Require evidence of Finder focus and the same window, a real first-click folder change, the provider's destination and callback order, and independent checks of both files. Never confirm Replace. Stop on a prompt or a destination mismatch.

## Gotchas

- No shortcut is registered in mouse-only mode. A Dock preopen works with **Click Hotbar**, but an outside press can close an auto-dismissing shelf before pickup.
- Check English and Brazilian Portuguese, especially **Arraste para copiar**, **Ocultar**, and **Limpar**. Check long names, both Finder appearances and the solid card under Reduce Transparency.
- Drop near each end of the tray and in the middle. The file and name should stay put as the shelf disappears. The hint and **Clear** sit on the side away from the drop. Try grabbing the file again as the grip appears. The grip moves the card. The name and icon drag a copy. Reduce Motion should leave the grip still.
- Press the file, reopen the shelf by shortcut without releasing, and move one point. The window moving should not start a drag. Move more than five points and check that the drag starts at the pointer. Cancel, then drag again without waiting for a return animation.
- Only eligible ordinary local files up to 16 MiB qualify. Links, unsupported metadata, packages and cloud placeholders are not a fallback route. If completion is uncertain, check the destination before clearing. A held reference lasts only for the running session.
