# Reopen from elsewhere

Opening Hotbar again from Finder, Spotlight, Apps or Terminal shows the shelf anchored like the shortcut does (the last Dock-click point on that display, else the Dock's midpoint), never at the pointer.

## Sub-features

- `C1` handles a double-click on the running app in Finder.
- `C2` handles Spotlight: ⌘Space, type the name, Return.
- `C3` handles Apps (Launchpad).
- `C4` handles `open -a` from Terminal.

## How to get to it (user POV)

- Double-click the app in Finder, pick it in Spotlight or Apps, or run `open -a` while it runs.

## Driving it with hotbar-drive

Preconditions:

- Baseline, with the pointer parked inside TextEdit (away from the Dock band and from any anchor x).

- **Finder.** Run `run C1`. It runs `open -R <app>`, finds the app's item in Finder's focused window through AX, and double-clicks it with real events. The log gains `trigger` and `show` with `reopen_other`, the shelf's midX is not the pointer x, and after Esc a shortcut press at the same pointer logs the same frame. The Finder window it opened is closed through AX.
- **Terminal.** Run `run C4` (`/usr/bin/open -a <app>`). It expects the same as C1.
- **Spotlight and Apps.** C2 and C3 report blocked with the reason. On Rick's Mac, Spotlight's ⌘Space is disabled (symbolic hotkey 64), and the stand-in is not in the Spotlight index (`mdfind -name` finds nothing), so neither can surface it. On the CI runner the Debug build is not in the index either. Neither case drives Spotlight yet: with the app indexed they report `not automated yet`.

## Gotchas

- `open -R` may reuse a Finder window you already had open. C1 closes only a window whose title wasn't there before.
- The stand-in in a development folder isn't indexed. A real app in /Applications will be, so recheck C2 and C3 against it.
