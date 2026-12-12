# Search, number keys and the filter

Typing a letter on the open shelf (or a digit while Number keys open apps is off) turns its header into a search field and shows every page's matches under their page titles, each app once and none missing from disk (within the filter's scope while a filter is on), with number badges on the first nine while Number keys open apps is on. That setting is off by default. When it's on, a digit's key-down darkens that tile of the page like a mouse-down and its key-up opens it, with no marks on the plain shelf, and with a search or a filter a digit opens the numbered result. The header's search button opens an empty field reading "Search" over the page as it is. ⌘F, or the filter button, opens the filter menu (All Apps, Running, Recently Used, Not Used in 30 Days, Category, This Page, All Pages). A filter titles the shelf "Running · 6" with a × that clears it. No matches show "No matches in Hotbar" with Spotlight's "On this Mac" apps and Add to <page>. Deleting the last letter ends the search (`search_closed` `clear`). Esc closes the missing-app popover first, then ends the search, then clears the filter, then closes the shelf. Nothing here takes focus from the front app. A filter with no results shows its own line, with All Pages while the scope is This Page; Recently Used and Not Used grey out when Spotlight is off.

## Sub-features

- `L1` searches as letters arrive, with the result count, then Esc ends the search before it closes.
- `L2` turns number keys on, holds Calculator's digit (the tile darkens, nothing launches), lets go (Calculator opens), and opens it again as the first result of a search. A held digit survives a refresh only if the same app stays in that cell.
- `L4` opens search from the header's button: an empty field with the placeholder Search over the unchanged page, then Esc closes the search and then the shelf.
- `L3` applies Running from ⌘F with the count in the title, clears it with ×, walks the Esc order, and checks Running again after Calculator quits.

## How to get to it (user POV)

- Open the shelf and type, press a digit (with Settings › Shortcuts › Number keys open apps on), press ⌘F, or click the magnifier in the header.

## Driving it with hotbar-drive

Preconditions:

- Baseline, on the fixture. L1 needs 1 to 6 fixture apps on disk whose file name holds "cal" (Calendar and Calculator), so every tile fits one row. L2 needs Calculator in the first nine cells (cell 8 of the fixture) and "calc" matching it first.

- **Search.** Run `run L1`. After a shortcut open it types `cal`. The log gains `search` lines `c`, `ca`, `cal`, and the last one's index is the number of fixture apps across every page whose name holds every word of the query (HotbarCore's `matches`, computed by the harness from file names). AX shows the search field holding `cal` and a tile for each expected app, TextEdit's text is unchanged and TextEdit keeps the menu bar. The first Esc logs `search_closed` `esc`, no `hide` follows within 0.5 s and no search text is left; the second logs `hide` `esc`.
- **Number keys.** Run `run L2`. It relaunches on its own copy of the fixture (`libraries/L2/`), written as schema 2 with `settings.numberKeys` true and the toggle and ⌥⌘1–3 a schema 1 file migrates to, and checks the file's `settings.numberKeys` is true. A shortcut open, then the digit for Calculator's cell held down: no `launch` while it's held, and the tile's mean luma over its middle 32 × 32 pt (captures `screens/L2_tile_rest.png` and `L2_tile_held.png`) drops by 10% or more (the pressed icon is 20% black over the icon). A `press` line on key-down, if the build logs one, is a note. Key-up logs `launch` with Calculator and reason `number`, then `hide` `launch`, and Calculator comes to the front. After a click back in TextEdit, a new open, `calc` (one `search` line with Calculator's count) and `1` log a second `launch` with reason `number`; the digit never joins the search text.
- **Filter.** Run `run L3`. It starts Calculator hidden in the background (`open -g -j -a`), so Running has an app. ⌘F puts Hotbar's menu window on screen with the seven items, and a click on Running logs `filter` `running/<scope>` whose index is the number of fixture apps running in that scope. AX shows the title `Running · <index>`. A click on the × beside the title (an AX button named Clear Filter, Remove Filter or Clear, else the first button right of the title) logs `filter_cleared` `x`, keeps the shelf open and brings the page title back. Running again, then `c`, logs `search` `c`; Esc 1 logs `search_closed` `esc` and keeps the filter, Esc 2 logs `filter_cleared` `esc` and keeps the shelf, Esc 3 logs `hide` `esc`.
- **Empty search.** Run `run L4`. After a shortcut open, a click on the header's AX button Search leaves the shelf open at the same frame and shows an AX text field with an empty value and the placeholder (AXPlaceholderValue) Search, no `search` line with text, and an AX tile for every page 1 app on disk, as before the click. Esc logs `search_closed` `esc`, keeps the shelf and removes the field; a second Esc logs `hide` `esc`.

In L2, the last open applies Running, searches for `calc`, and holds `1` while clicking the filter token's ×. Calculator remains first. Key-up must launch it exactly once. In L3, the case quits the Calculator it started after the shelf closes. Reopening Running must show the new count without Calculator. If Calculator was already running before L3, the case leaves it alone and notes the skipped quit check.

## Gotchas

- The harness counts matches by file name. The shelf names apps by display name, which is the same for the fixture's system apps in English. On another language the count check can fail while the app is right.
- A case that launched Calculator terminates it as it ends, like A9.
- L2's darkening check reads pixels, so it needs the screen-capture grant. Without it the check is recorded as not run, not as a pass.
- The scope lasts while the app runs and isn't saved, so after a relaunch it reads `this_page` unless a case changed it since. L3 accepts either and counts in the scope the line names.
