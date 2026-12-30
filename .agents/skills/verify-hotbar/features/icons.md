# Page and icons

The shelf shows one page of the user's library at a time: its title, a hairline, then up to 24 real app icons in a 6 × 4 grid, as tall as the fullest page needs (Paper "1 Shelf"). Moving between pages is [Pages](./pages.md). There's no hover highlight. Arrow keys put a focus ring and fill on a cell (`focus` with reason `arrow`), Return opens it (H7, [Pages](./pages.md)), and moving the pointer or scrolling hides the ring, which no case covers. Resting the pointer on an icon shows the app's name above it after about half a second, then at once on the next icon until the pointer leaves the grid or the shelf closes. A press before the delay keeps that icon's name from showing. When a flip or a page switch commits, a label already showing moves to the icon that lands under the pointer, even in the same cell, and logs a new `label` line. No case covers that. Pressing an icon darkens it about 20%, and releasing on it launches the app (A9). A press that moves more than 5 pt lifts the icon into a drag instead and launches nothing ([Filling pages](./filling.md)). An app that isn't on disk shows a dimmed tile with a "?", doesn't darken, and opens the missing-app popover on release instead of launching (J6). A load problem adds a 56 pt notice strip above the title (J7), and on the second day of use the ask card takes the same strip when no notice shows ([The ask card and Feedback](./ask-card-and-feedback.md)).

## Sub-features

- `H1` resting on an icon shows its name after about 500 ms, then at once on the next icon.
- The pressed state and the launch on mouse-up are A9, in [Outside click and launch](./outside-click-and-launch.md). On the real app every case except J1 to J7 runs on the fixture library, so each screenshot of the open shelf shows the real grid. The J cases relaunch on their own libraries.

## How to get to it (user POV)

- Open the shelf. The pages come from `~/Library/Application Support/Hotbar/library.json`. With no file and no readable `library.backup.json` beside it, it starts from one empty "Untitled" page with no shortcut (page shortcuts are opt-in) and no Show shelf shortcut, opens onboarding ([Onboarding](./onboarding.md)) and writes nothing until an answer does. A missing file with a readable backup opens the backup. A file it can't read is set aside, and the backup, or else up to 24 of the Dock's apps on a page titled "Everyday" with ⌃⌥⌘H, opens under a notice strip. A newer Hotbar's file opens read-only (J7).
- Rest the pointer on an icon, then move to the next one.

## Driving it with hotbar-drive

Preconditions:

- `launch` writes the fixture library to `<evidence dir>/library.json` and starts the app with `HOTBAR_LIBRARY` pointing at it. Page 1 (id `fixture`) is titled "Fixture" and holds up to 24 apps that ship with macOS, Safari first and Calculator in cell 7 (second row, second column). Page 2 (`fixture-2`, "Second") holds up to 12 other system apps with System Information first, and page 3 (`fixture-3`, "Third") up to 9 with Audio MIDI Setup first. Neither holds an app from page 1, TextEdit or Calculator. The baseline puts the app on page 1, so every case outside the Pages and Filling features sees page 1. `hd fixture PATH` writes the same file, and `--pages N` writes N pages for a bench.
- H1 needs the real app and a fixture page of at least 10 apps: it rests on cells 8 and 9 (Preview and Stickies on a full page). Otherwise it reports blocked.
- Icon points come from the logged frame. Cell i is at column i % 6 and row i / 6, in 96 pt cells that start 32 pt in from the shelf's left edge and 73 pt below its top, or 129 pt while the notice strip or the ask card adds 56 pt. The harness counts only the notice; runs start on an empty preferences domain, so the card shows only in M1 and M2.

- **Name label.** Run `run H1`. It opens with the shortcut, puts the pointer on the title bar, then moves it in one step onto cell 8 (Preview). The log gains no `label` line for 300 ms, then a `label` line with `app` set to Preview's bundle ID 300–1000 ms after the move. One step onto cell 9 logs Stickies' label within 250 ms. Both timings are measured on the state log's clock from when the move was posted, so a slow harness step can't fail them (run 48382127966's H1 did before). Esc closes the shelf. The `H1_*_name-label` and `H1_*_next-name-label` screenshots show each label.

## Gotchas

- The app logs `label` only when the label is drawn. That needs the icon's name, which arrives with the icons a moment after launch. A label that appears only because the icons landed under a pointer already past the delay isn't logged.
- When the shelf opens under a resting pointer, AppKit sends an enter event, so that cell's label delay starts with no motion. In run 48172250312 the pointer was still on Calculator from F3, Calculator's label showed 530 ms after the open, and Preview's then came at once. H1 parks the pointer on the title bar first for that reason.
- A glide crosses other cells and restarts the delay on each, so H1 moves in one step and takes its start time before the move.
- No name label shows during a drag over or from the shelf, and an app dragged in from outside clears the label and its delay. During a drag the label's pill shows why a drop is refused instead ([Filling pages](./filling.md)).
- On macOS 27, `/Applications/Safari.app` is a symlink into the Safari cryptex. The app resolves symlinks before it reads an icon, so Safari shows no alias arrow.
- Icons are rasterized off the main actor at the sharpest screen's backing scale, 1× on the VM. Until then the tiles show faint placeholders.
- Only screenshots show the darkening. In run 48172250312, Calculator's tile averaged 136 at rest and 109 with the button held (0.80), and the Clock tile beside it didn't change.
