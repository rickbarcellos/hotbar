# Full screen and Spaces

The shelf opens on whatever Space the user is on, over a full-screen app or on another desktop, without switching Spaces and without stealing the full-screen app's focus.

## Sub-features

- `D1` opens with the shortcut over a full-screen app: no Space switch, and the app keeps the menu bar.
- `D2` returns focus to the full-screen app on Esc.
- `D3` opens from a Dock click in full screen inside that Space.
- `D4` closes after D3 and stays in the full-screen Space with the app in front.
- `E1` opens with the shortcut on another desktop, with no switch, and Esc leaves the user there.
- `E2` opens from a Dock click on another desktop, with no jump back, and Esc leaves the user there.

## How to get to it (user POV)

- Put an app in full screen, then use the shortcut or reveal the Dock at the bottom edge and click Hotbar.
- Switch to another desktop with ⌃→ or ⌃←, then use either trigger.

## Driving it with hotbar-drive

Preconditions:

- D1–D4 and G4 set TextEdit's `AXFullScreen` to true, and every other case sets it to false. The runner waits up to 4 s for the attribute, then 1.2 s more.
- E cases need a neighbouring desktop (type 0 in SkyLight's Space list) on the built-in display, or on the first display when none is built in (the hosted VM). When there is none, the runner opens Mission Control with its app, presses **add desktop** in the Spaces bar through AX, and records the new Space in the session. Cleanup removes that desktop with its Spaces bar button's `AXRemoveDesktop` action and reports it as `desktop_removed` in `cleanup.json`.

- **Full screen, shortcut.** Run `run D1`. No `space_changed` follows, SkyLight's current Space per display is unchanged, and TextEdit stays in front.
- **Full screen, Esc.** Run `run D2`. `ghi` lands in the full-screen TextEdit.
- **Full screen, Dock.** Run `run D3`, then `run D4`. The bottom-edge push reveals the Dock in the full-screen Space. The click opens in that Space with no Space change. A second Dock click closes, the Space stays, and TextEdit is in front.
- **Another desktop.** Run `run E1` and `run E2`. The runner posts the user's ⌃→ (or ⌃←) and waits for the Space change, then expects the same no-switch evidence. Esc then closes the shelf, and both cases fail if the Space map changes within 0.6 s. When Hotbar was active, its `hand_back` line must have reason `hide`: TextEdit has no window on that desktop, so Hotbar steps aside instead of activating it. Each case posts the switch back and waits up to 3 s. Nothing checks that per case; `cleanup.json`'s `spaces_match_start` does.

## Gotchas

- Space ids come from SkyLight's private read calls, which need no permission. Compare whole maps (display UUID to Space id), not one id.
- On another desktop the front app belongs to whatever is there. Cases there never type, and Esc goes only to a key shelf.
- `on_active_space` (NSWindow.isOnActiveSpace) reads false for the `.canJoinAllSpaces` panel right after a switch to another desktop, while the window server lists the shelf on screen there. Both apps do this. The cases record it as a note and prove "appears there" with the on-screen window at the logged frame.
- If a case throws on another desktop, it still posts the switch back, and a run that finishes restores the Spaces after its last case. Only an aborted or killed run leaves it there, and then `cleanup.json` reports `spaces_match_start: false`.
- D3 and D4 fail on a single display: a known macOS limit that Rick accepted for v1 (DESIGN.md in hotbar-studio). Report that failure as known, not as a regression. If they pass on one display, macOS changed, so say so. The Dock click activates Hotbar, and about 0.4 s later macOS leaves the full-screen Space for Desktop 1: the state log has `app_activated`, `show`, then `space_changed`, and the screenshot shows Desktop 1 with Hotbar in the menu bar. D1 and D2 pass because the shortcut doesn't activate the app. On Rick's Mac, where the second display showed a desktop, D3 and D4 passed. E2 passes: from a desktop, the same activation switches nothing.
- The D3/D4 switch doesn't depend on Hotbar's windows, and nothing tried so far stops it (prototype runs 48146197489 to 48154429949). The Dock activates Hotbar before the reopen event arrives, so an own reopen handler changes nothing. Panels on screen in the full-screen Space at the click didn't stop it. Handing activation back to TextEdit 98 ms after the click didn't either: the switch still landed at about +400 ms. Plain NSWindows, including the anchors, never appear in another app's full-screen Space.
- Hotbar's anchor windows are the only windows on a fresh desktop, so switching there can make Hotbar the active app before any trigger: E1's log starts with `app_activated` for Hotbar. A close then runs the hand-back. In run 48336257635 the hand-back activated TextEdit and macOS switched back to Desktop 1 after Esc in E1 and E2. Since 953075c Hotbar hands focus back only to an app with a window on screen, and otherwise hides and lets macOS pick, which kept M2's behaviour (E2 in run 48182205625: Spaces unchanged, Finder in front).
- On macOS 27 the Dock's `mc` AX group lists no children, even while Mission Control is open. The runner hit-tests the top of the display to reach the Spaces bar (`mc.spaces`) and its **add desktop** button (`mc.spaces.add`).
