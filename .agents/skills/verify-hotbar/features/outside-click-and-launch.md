# Outside click and launch

Unless Settings › Closes on is Click Hotbar (it's Click away by default), a click with any button anywhere outside the shelf closes it, along with the missing-app popover. A left click closes it as the button comes up, and a drag and drop, wherever it's let go, doesn't close it. The other buttons, and a press on the menu bar, close it as they go down. While adding apps no outside click closes it ([Closes on](./closes-on.md)). A click on Hotbar's own windows, the popover or Locate…'s open panel, isn't outside. Away from the Dock, focus stays where the click went; a click in the Dock band hands focus back as Esc does ([Dock click](./dock-click.md)). Pressing an app icon darkens it, and releasing on it launches that app and closes the shelf, or leaves a Click Hotbar or Pointer leaves shelf open with the app in front ([Closes on](./closes-on.md)). Number keys and Return launch the same way ([Search, number keys and the filter](./search-and-filter.md)). Moving more than 5 pt with the button down lifts the icon into a drag instead, so nothing launches. Let go on the shelf and it drops there or springs back. Let go off the shelf and the app leaves that page while the shelf stays open (J5, [Filling pages](./filling.md)). A page change while the button is held cancels the press. A tile whose app is missing doesn't darken, and releasing on it opens the missing-app popover instead of launching, with the shelf left open (J6). The launched app comes to the front, whether or not it was already running and whichever trigger opened the shelf.

## Sub-features

- `A8` closes on an outside click, and TextEdit keeps focus.
- `A9` darkens an icon on mouse-down and launches it on mouse-up, and that app comes to the front. A running app comes forward from a shortcut-opened shelf and from a Dock-opened one.
- `A13` closes on a click on TextEdit's File menu, and the menu stays open.

## How to get to it (user POV)

- With the shelf open, click another window or the desktop.
- With the shelf open, click an app icon.

## Driving it with hotbar-drive

Preconditions:

- Baseline. For A9, note whether Calculator was already running, because only a Calculator this run started gets terminated.
- The fixture page puts Calculator in cell 7 (see [Page and icons](./icons.md)).

- **Outside click.** Open with the shortcut, then click inside TextEdit away from the shelf (`run A8`). The runner checks that the window under the point is TextEdit's first. The log gains `hide` with reason `outside_click`, `lsappinfo` shows TextEdit in front, and AX keyboard focus is in TextEdit. N4 holds the button first ([Closes on](./closes-on.md)).
- **Another app's menu bar.** Run `run A13`. It opens with the shortcut and clicks File in TextEdit's menu bar. The log gains `hide` `outside_click`, TextEdit stays in front, and one of its windows is at the pop-up menu level 0.3 s later. Esc closes the menu.
- **Launch.** Run `run A9`. It opens with the shortcut, glides to Calculator's cell and holds the button. The log gains `press` with `app` `com.apple.calculator`, no `launch` arrives for 0.5 s, and the shelf stays on screen; the `A9_*_button-held` screenshot shows the darker icon. On release the log gains `launch` for Calculator, then `hide` with reason `launch`, and within 5 s `lsappinfo` shows `com.apple.calculator` in front. With Calculator now running, the case clicks TextEdit, opens with the shortcut and clicks Calculator again, then does the same from a shelf a Dock click opened. Each time Calculator comes to the front, and it is still in front 1 s after the last launch. The runner terminates the Calculator it caused.

## Gotchas

- The real app's icon points come from its grid (see [Page and icons](./icons.md)). The stand-in keeps its fixed grid: Safari first, Calculator second, 96 pt cells from (24, 52). It logs no `press` or `launch`, so A9 reports blocked there; F3 still runs.
- A launch doesn't call `NSApp.hide`, because the launched app takes focus. So a Dock-opened shelf leaves Hotbar active until that app activates. If the launch fails, Hotbar hands focus back as it does after Esc.
- A TextEdit click point the shelf covers, with a 12 pt margin, is skipped: three usual points first, then a 20 pt grid over TextEdit's text area. Among the rest a point where TextEdit's window is on top wins (another window, such as Calculator after A9's first launch, can cover one); if none is, the first free point is used. The case is blocked only when the shelf covers every point.
