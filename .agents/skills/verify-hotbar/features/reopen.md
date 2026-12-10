# Reopen from elsewhere

Opening Hotbar again from Finder, Spotlight, Apps or Terminal shows the shelf anchored like the shortcut does per Settings › Placement (with the default Dock icon and Centre: the last Dock-click point on the display under the pointer, else the midpoint of that screen's Dock edge), never at the pointer, unless the pointer is in the Dock's band. There Hotbar can't tell the reopen from a Dock click, so it places the shelf at the pointer as a Dock click does, logs `dock` and keeps that point as the display's Dock-click point. It opens on the page committed last since Hotbar launched.

## Sub-features

- `C1` handles a double-click on the running app in Finder.
- `C2` handles Spotlight: ⌘Space, type the name, Return.
- `C3` handles Apps (Launchpad).
- `C4` handles `open -a` from Terminal.

## How to get to it (user POV)

- Double-click the app in Finder, pick it in Spotlight or Apps, or run `open -a` while it runs.

## Driving it with hotbar-drive

Preconditions:

- Baseline. C4 parks the pointer inside TextEdit; C1's pointer ends on the Finder item it double-clicks. Either point must be outside the Dock band, or the app reads a Dock click, and more than 4 pt from the shelf's centre x.

- **Finder.** Run `run C1`. It runs `open -R <app>`, finds the app's item in Finder's focused window through AX, and double-clicks it with real events. The log gains `trigger` and `show` with `reopen_other`. The case checks the `show`, the shelf window at that frame, and a midX more than 4 pt from the pointer x. It closes the shelf with Esc and checks `hide` `esc`, then `hand_back` naming Finder, the app in front before the reopen, with Finder in front and holding keyboard focus. Then it checks that a shortcut press at the same pointer logs the same frame. The Finder window it opened is closed through AX.
- **Terminal.** Run `run C4` (`/usr/bin/open -a <app>`). It expects the same as C1, except that Esc hands focus back to TextEdit and Finder never comes forward.
- **Spotlight and Apps.** C2 and C3 report blocked with the reason. On Rick's Mac, Spotlight's ⌘Space is disabled (symbolic hotkey 64), and the app under test (the Debug build or the stand-in) is not in the Spotlight index (`mdfind -name` finds nothing), so neither can surface it. On the CI runner the Debug build is not in the index either. Neither case drives Spotlight yet: with the app indexed (and, for C2, ⌘Space on) they report `not automated yet`.

## Gotchas

- `open -R` may reuse a Finder window you already had open. C1 closes only a window whose title wasn't there before.
- Onboarding's Look and Done steps open the shelf themselves as `trigger` and `show` `reopen_other` lines with no user reopen; the panel stays not key.
- An app in a build folder isn't indexed. A real app in /Applications will be, so recheck C2 and C3 against it.
- A reopen while the shelf is open closes it (`same_trigger`) along with the missing-app popover ([Filling pages](./filling.md)). A reopen within 500 ms of the mouse-up of an outside click in the Dock band is swallowed, whichever trigger the reopen is. Its `trigger` line names the trigger the pointer gives (`dock` while the pointer is still in the band, `reopen_other` once it has left) with reason `swallowed`, and Hotbar hands focus back. A reopen makes Hotbar active, so closing a reopened shelf hands focus back: in run 48336257635 C1's Esc logged `hand_back` to `com.apple.finder` and C4's to `com.apple.TextEdit`. C1 and C4 check that line since M5. Esc refuses unless the reopened shelf is key, which blocks the case with the last state line.
- With no Dock click since the app launched, the shelf is centred on the screen (x = 960 on the 1920 pt runner screen), so C1 would fail falsely if the Finder item landed within 4 pt of it. After a Dock click the shelf centres on that click's x, clamped to the screen, and the 4 pt clash moves with it. In `run all`, B6's click on a right-side Dock comes just before C1.
