# Pages

The shelf holds every page of the user's library on a vertical strip and shows one at a time. A trackpad swipe moves the strip with the fingers and, on release, settles on the next or previous page. A mouse-wheel notch flips one page, and Page Up or Page Down switches at once (`page` with reason `key`; no case covers it). While a search or filter shows, the wheel and trackpad turn its result pages instead. Dots at the right edge mark the current page when there are two or more. The title opens a menu of the pages with a check on the current one, and choosing a page jumps to it. A page has only the shortcut it holds; one without (Settings › Pages shows Record) has none. A new page gets the lowest free ⌥⌘1 to ⌥⌘9, or none once all nine are taken, and only a schema-1 library's pages get ⌥⌘N by position when it loads, skipping any the toggle or another page uses. A page shortcut opens the shelf on that page without taking focus, switches to that page while the shelf is open, and closes the shelf when it's already on that page. While an icon or an app from outside is dragged, holding it half a second on the band under the header, the bottom band or a page dot turns to that page (J4, [Filling pages](./filling.md)). The Show shelf shortcut (⌃⌥⌘H in the fixture; a first run has none until onboarding records one), the Dock and reopens from Finder, Spotlight or `open -a` open on the page committed last, until Hotbar quits.

## Sub-features

- `H2` a trackpad swipe flips exactly one page, however far it goes. A short slow swipe, a mostly sideways swipe, and a swipe past either end of the strip flip nothing.
- `H3` a wheel notch flips one page, and notches past either end flip nothing.
- `H4` the dots mark the current page after a page shortcut opens the shelf and after a flip.
- `H5` the title's menu lists the pages in order with ✓ on the current one and their shortcuts, choosing one jumps to it, and Esc closes the menu before the shelf.
- `H6` page shortcuts open on their page without taking focus, switch pages while open, and close on their own page. ⌃⌥⌘H then reopens on the last page.

## How to get to it (user POV)

- Open the shelf and swipe up or down with two fingers over it, or turn the mouse wheel one notch.
- Click the title, or the chevron after it, and choose a page.
- Press ⌥⌘ and a page's number, with the shelf open or closed.

## Driving it with hotbar-drive

Preconditions:

- The real app's Debug build. The stand-in has one page, so every Pages case reports blocked there.
- The fixture library from `launch`: page 1 is the Fixture page (`fixture`), page 2 is "Second" (`fixture-2`, System Information first), and page 3 is "Third" (`fixture-3`, Audio MIDI Setup first). See [Page and icons](./icons.md). The fixture is a schema-1 file, so its pages take ⌥⌘1 to ⌥⌘3 by position when it loads. Unless the library has exactly the fixture's three pages, each with apps, the cases report blocked. They also report blocked while a notice strip shows, because their title, pitch and dot points don't add it.
- Baseline, which also puts the app back on page 1 (*Baseline page reset* in SKILL.md).

- **Swipe.** Run `.agents/skills/verify-hotbar/scripts/hd run H2`. It opens with ⌃⌥⌘H, checks that `show` names `fixture`, and posts each swipe over the middle of the grid with `hd scroll --gesture`'s events. Three swipes on page 1 log no `page` line within 1 s: 12 steps of −3 pt 60 ms apart, a long swipe toward earlier pages, and 12 steps that each go four times as far across as up, about 0.47 pitch up in all. A long swipe toward later pages (24 steps, at least 1.5 pitches in all, where the pitch is the shelf's height less 56 pt) logs exactly one `page` line, reason `trackpad`, page `fixture-2`, and the shelf stays open. The runner then holds cell 0, drags it to the title bar (28 pt below the top, mid-width) and lets go there: the log gains `press` with System Information's bundle ID, and no `launch`, `move` or `remove`. Another long swipe reaches `fixture-3` (`press` names Audio MIDI Setup), a swipe toward later pages there logs no `page` line and cell 0 still names Audio MIDI Setup, and two swipes back log `fixture-2` and `fixture`, where cell 0 names Safari. Esc closes it.
- **Wheel.** Run `run H3`. One notch at a time (`hd scroll --wheel -1` goes toward later pages) logs `page` with reason `wheel` on `fixture-2` and `fixture-3`. Two notches past the last page, 0.3 s apart, log no `page` line, and two notches back reach `fixture`, where one more notch logs nothing. A press on cell 0 names page 2's, page 3's and page 1's first app.
- **Dots.** Run `run H4`. ⌥⌘1, ⌥⌘2 and ⌥⌘3 each open the shelf on their page (each earlier page is closed with its own shortcut first), then a notch flips back to `fixture-2`. After each, the runner captures the shelf to `screens/H4_dots_<page-n or after-flip>.png` and reads the dot column: its centre is 24 pt in from the right edge, it is centred on the grid's middle, and it is `20 + 12 · (pages − 1)` pt tall with page 1 on top. The current dot's capsule must be bright 7 pt above and 7 pt below its centre, and 7 pt above every other dot must be background.
- **Menu.** Run `run H5`. It opens with ⌃⌥⌘H and clicks the title at 60 pt from the left edge and 28 pt below the top. The log gains `menu_opened`, a Hotbar window at menu level appears, and AX lists "Fixture", "Second" and "Third" in order, ✓ on "Fixture" only, with key equivalents 1, 2 and 3 and modifiers ⌥⌘. A click on "Third" logs `page` with reason `menu` on `fixture-3` and `menu_closed`, and the menu window goes away. Reopened, the menu has ✓ on "Third". Esc logs `menu_closed` and no `hide` within 0.6 s, and the shelf stays on screen. A second Esc closes the shelf.
- **Page shortcuts.** Run `run H6`. With the shelf closed, ⌥⌘2 logs `trigger` and `show` with trigger `page_shortcut` on `fixture-2`, `lsappinfo` keeps TextEdit in front, and no `app_activated` names Hotbar. ⌥⌘3 logs `page` with reason `shortcut` on `fixture-3` and no `hide`. ⌥⌘3 again logs `hide` with reason `same_trigger`, AX focus is in TextEdit, and a typed `j` lands in it. ⌃⌥⌘H then shows `fixture-3`, Esc closes, and ⌥⌘1 shows `fixture`.

## Gotchas

- On the CI runner each posted event takes about 50 ms, so a 24-step swipe takes about 1.2 s. The app measures release speed over the last 50 ms and reads 0 with fewer than two events in that window, so on the runner a swipe mostly commits on distance (40% of the pitch), not speed. The cases hold on both machines anyway. The long swipe travels at least 1.5 pitches. The short swipe travels 36 pt (8% of a 432 pt pitch) at 3 pt an event, under 0.11 pt/ms on Rick's Mac too (60 ms between events). The sideways swipe travels about 47% of the pitch up, so only the axis lock keeps it from flipping.
- Each flip check waits 0.8 s for the strip to settle before the next input. The app accepts a click only on the page it's flipping to, where that page is on screen, so an earlier press can miss.
- A press on cell 0 drags to the title bar before it lets go, so the icon drag is cancelled inside the shelf and nothing launches. Letting go off the shelf would take the app off the page (M4, [Filling pages](./filling.md)). If a launch slips through anyway, the case fails on `launch` and the runner terminates the app it started.
- The page menu runs its own event loop. The runner reads it from the AX tree outside the menu bar, and `AXMenuItemCmdModifiers` is 2 (Option) for ⌥⌘. Its window is at the shelf's own level (`.popUpMenu`), so the click rule tells the two apart by window, not by level.
- With the menu open, Esc goes to the menu only. Inside `hd run` the runner sends that Esc only while the menu window is on screen. The baseline closes a menu a failed case left open.
- H4 needs screen capture, which the CI runner grants and Rick's Mac doesn't, so H4 reports blocked there. A bright sample must be at least 140 of 255 and each background sample at least 60 below the dimmer bright one. The capture is at the display's backing scale, 1× on the VM.
- The page the toggle triggers open on lives in memory, so a relaunched app starts on page 1.
- GitHub's macOS image has Reduce Motion on, so on the runner a trackpad release settles in 150 ms and a wheel notch swaps at once instead of springing. H2 and H3 check pages and hit-testing, which don't change. The flip bench forces the springs and records the system setting (*Where to drive* in SKILL.md).
- A page-shortcut open never makes Hotbar active, so closing with the same page shortcut logs no `hand_back` (H4 to H6 in run 48336257635).
- Precise scrolling without a gesture phase flips one page per 30 pt. Trackpads and the posted swipes always carry a phase.
- A page shortcut while an icon is lifted switches pages under the drag, or closes the shelf when it names the shown page, which cancels the drag ([Filling pages](./filling.md)). No case covers it.
- Choosing the current page in the menu does nothing, and closing mid-flip settles on the committed page. A page shortcut another app already holds doesn't register, with no message, and the page menu still lists it. No case covers these.
- Page shortcuts don't register while Settings › Shortcuts › Global shortcuts is off or a recorder is listening ([Settings](./settings.md)).
