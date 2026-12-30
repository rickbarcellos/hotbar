---
name: verify-hotbar
description: Drive Hotbar, the macOS shelf app, the way a user does (⌃⌥⌘H, real Dock clicks, Esc, outside clicks, pressing and launching icons, name labels, page flips, page dots, the page menu and page shortcuts, dragging apps in from Finder, reordering, dragging across pages and off the shelf, missing-app tiles, library recovery, File Tray, Settings and the shortcut recorder, dragging pages in Settings, Organize, Closes on, Copy Picture, the Dock icon's color, Brazilian Portuguese, the update question, search, number keys, the filter, the ask card, Feedback, first-run onboarding, full screen, Spaces, Stage Manager, two displays), on a GitHub-hosted macOS runner by default or on Rick's Mac for what a VM can't do, and prove focus, placement, Space and library behaviour from the app's HOTBAR_STATE_LOG plus outside observation. Use it to verify shelf open, close, focus and editing behaviour or to rerun the S2 checklist instead of clicking through it.
---

# Verify Hotbar

The harness is `hotbar-drive`, a SwiftPM CLI in `Tools/HotbarDrive/`. It posts real keyboard, mouse, drag and scroll events, reads the Dock's, TextEdit's, Finder's and Hotbar's Accessibility trees, lists on-screen windows, reads Spaces, and reads the app's own state log. TextEdit stands in for the user's app. Run it through the helper `scripts/hd`, which rebuilds the tool when its sources change. Every command below assumes the repo root as the working directory.

Drive on the hosted CI runner by default (*Where to drive*). The default target is the real app's Debug build, which writes the state log. The S2 spike stand-in (`S2FocusSpaces.app`) is the other option: it runs the A to G cases on its own fixed grid and has no name labels. See *Stand-in versus the real app* before you carry a result from one to the other.

## Where to drive

**CI first.** `.github/workflows/e2e.yml` runs on GitHub's hosted `xcode-27` image (macOS 27, Xcode 27.2). It is `workflow_dispatch` only. Its inputs are `cases`, space-separated ids, `all` or one of the three words below (empty runs doctor only), `screenshots` (default on), `bench` (default off), `idle_seconds` (default 300, at most 900), `macos26` (default off) and `updater` (default off; builds the Debug app with the rehearsal updater for U5 to U8).

`smoke`, `installer` and `languages` each go alone in `cases` and run a separate job in place of the steps further down. That job ignores `idle_seconds` and `updater`, and only `languages` looks at `screenshots` and `bench`.

- `smoke` runs `Tools/Distribution/check-candidate.sh`. It builds the Release app, checks the bundle, makes the disk image and checks that it is under 4,500,000 bytes. It mounts the image, copies the app out, verifies the copy and its Finder icon, and checks that the copy opens its first-run window and quits. Then it builds the Debug app and hotbar-drive and runs a fixed list of cases (`cases=(…)` in the script) without screenshots. Every listed case must pass, so `blocked` fails too. It uploads nothing.
- `installer` runs `Tools/Distribution/preview-image.sh`. It makes the same Release, disk image and copied-app checks, without the size limit. Then it opens the mounted image in Finder in light and in dark appearance, captures each window and fails if the two captures are identical. It runs no cases. It uploads only the encrypted captures, as `finder-<run id>`, kept for one day.
- `languages` runs the `smoke` script with two additions: the copied Release app must open its Portuguese welcome window, and R1 to R4 join the cases. It uploads one encrypted capture of the Pages settings window, as `localization-<run id>`, kept for one day. It runs only on the `beta-localization-check` branch with `screenshots` and `bench` both off, and `screenshots` is on by default. Otherwise both jobs are skipped and nothing is checked.

With `macos26` on, a first job builds the Debug app and hotbar-drive on `xcode-27`, and the cases run on the `macos-26` image, which has no Xcode 27. That is the oldest macOS Hotbar supports. It takes two Macs, and it can't be combined with `updater` or `bench`. There a `blocked` case fails the job too.

For any other `cases` value, the job does these steps:

1. Builds the Debug app into `build/DerivedData` and builds hotbar-drive.
2. Launches the app and TextEdit, then runs `doctor`. The job fails here if the VM isn't drivable.
3. Runs the cases with `--immediate`, because no person is at a hosted VM.
4. Always cleans up.
5. With `bench` on, builds this ref's and `main`'s Release apps and writes a six-page fixture with a color on each page (`hd fixture --pages 6`), so every flip changes the Dock icon's color. It runs the open bench (`HOTBAR_BENCH`, checked by `Tools/Bench/analyze.py`), alternating main, this ref, main, this ref. The flip bench (`HOTBAR_FLIP_BENCH`, up to 180 s a run, checked by `Tools/Bench/analyze_flips.py`) then alternates the same way on the same file. Outside clicks don't close the shelf during the flip bench; any other close, icons that never load, 5 s without a display-link tick or the 180 s cap stops it with an `error` row naming the stage and reason, which `analyze_flips.py` prints before failing. Then this ref's app starts on its own copy of the library (`bench/idle/library.json`). The step opens the shelf with the shortcut, moves cell 0 to cell 1 with `hd reorder`, closes the shelf, checks that the file changed and `library.backup.json` exists, and runs `hd idle` for `idle_seconds`. A timer the save left running would show there. The CSVs, `analyze.py`'s verdicts, `flips_main_1.txt`, `flips_head_1.txt` and round 2's, `reorder.txt` (with `reorder.log`) and `idle.json` land in `bench/`, and the job summary repeats them. These are VM numbers: compare this ref with main from the same run, never with hardware. The step warns rather than fails, because the budget is a hardware target. Runner numbers vary by VM: M2 runs showed about 0.6 to 0.9 ms p50, and in run 48336257635 main showed 0.42 to 0.43 ms p50 and 0.72 to 0.89 ms p95. A flip-bench failure of this ref warns the same way. GitHub's macOS image has Reduce Motion on, which would turn flips into a 150 ms settle and instant wheel swaps, so the flip bench forces the springs, writes the system setting in its `system_reduce_motion` column, and `analyze_flips.py` fails a run whose flips settle in under 0.25 s. The runner's display is 60 Hz, so its flip numbers are a 60 Hz proxy for 120 Hz hardware.
6. Uploads the evidence directory as the artifact `hotbar-e2e-<run id>-<attempt>`, with `doctor.json` and `screens/` added.

The job summary gets a pass/fail table. Any `fail`, `aborted` or `not run` case fails the job; `blocked` doesn't. Start the runs a change needs without asking (`gh workflow run e2e.yml --ref <branch> -f cases="A1 A2 A3"`): Rick gave a standing go-ahead for this workflow. Batch the cases into one run, and rerun only after a failure or a new head. Read the results with `gh run download <run id>`.

On the hosted runner:

- The image's TCC database grants Accessibility, PostEvent and ScreenCapture to the job's processes (`actions/runner-images`, `configure-tccdb-macos.sh`). It does not grant Input Monitoring. With `GITHUB_ACTIONS=true` and `RUNNER_ENVIRONMENT=github-hosted`, the guard runs without its event tap when the tap can't be created, and `doctor` doesn't count `listen_events` as a problem. Self-hosted runners keep the guard.
- The runner has one Apple Virtual display at 60 Hz, 1024 × 768 pt. G1 to G4 report blocked there and run only on Rick's Mac. G5 is blocked everywhere. D3 and D4 fail there, because on one display the Dock click's activation makes macOS leave the full-screen Space, a known macOS limit (features/spaces.md). Under `cases=all` that fails the job, so read those two failures as known. `all` also no longer fits the job's 45-minute limit: at ed15c18 the cases alone took about 47 minutes. Run A to N with P in one run, and O, R and T in another.
- E1 and E2 add Desktop 2 through Mission Control's Spaces bar, and cleanup removes it. F1 to F3 turn Stage Manager on through Control Center and confirm its first-run onboarding. See the spaces and stage-manager feature files.
- A9, F3, H1 and the Pages cases run on the fixture library that `launch` writes: page 1 with Calculator in a known cell, then pages 2 and 3 (features/icons.md). Each J case relaunches the app on its own library and then on a fresh copy of the fixture (*Relaunching on a library*). The runner keeps the state-log line a relaunch starts at only for that `hd run`, and the job runs every case in one. A later `hd run` on the same session reads page and notice state from the start of the log. After J7 it still counts the read-only notice, so the Pages cases report blocked and the cases that press icons aim 56 pt low. Run `hd launch` again before it. H4 reads the page dots from a capture of the shelf, so it needs the runner's screen-capture grant and reports blocked on Rick's Mac. C2 and C3 report blocked because the Debug build is not in the Spotlight index, and neither case drives Spotlight yet.
- O1 to O6 relaunch on a library file that doesn't exist, with an empty preferences domain, so the app opens its first-run window, and each ends by relaunching on the fixture with an empty domain again (features/onboarding.md). O3 also quits and reopens on the same library and preferences with `relaunchKeeping`, as a user coming back.
- Each posted event takes about 50 ms on the runner, against 10 ms on Rick's Mac, so glides run about five times slower. Each `click` step records `glide_ms`.

**Rick's Mac only for what a VM can't do**: two displays (G1–G4), 120/180 Hz latency (S1's `run_s1_hotkey_e2e.sh`), a physical display change (G5, which hotbar-drive reports blocked everywhere, so check it by hand). A local run needs Rick's explicit OK in the current task, for the cases he names. Without it, post no input and launch nothing on screen there.

## Before you post any input

- Locally, posted events move the real pointer and keyboard on Rick's Mac. Drive only with his explicit OK in the current task, and in the mode he named: idle-gated (the default, `--idle 10`) or immediate (`--immediate`).
- Every input command starts a listen-only event tap. An event this process didn't post (a person touching the Mac) stops input within 10 ms, and held keys and buttons are released. Null events and events the window server derives from ours (they carry our pid) don't count.
- What happens after a trip depends on the command. `run` restores the settings snapshot, waits for the idle gate again, and retries the tripped case from its baseline, up to 20 trips. `key --repeat` waits for idle and resumes at the press it was on. Other primitives exit with status 1.
- The idle gate waits until IOHIDSystem's HIDIdleTime reaches the threshold before launching and before the first event. A person moving the mouse during the wait only delays it.
- Other apps' always-on-top windows can cover the Dock (Wispr Flow on Rick's Mac). The Dock click waits 2.5 s for the window to move, then refuses with its owner and bounds rather than clicking it.
- The process needs Accessibility, post-event and listen-event access. `doctor` preflights all three without prompting. Never call `screencapture` directly, AppleScript to another app, or anything else that shows a permission prompt. `hd screenshot` and `run --screenshots` capture only when screen capture is already granted (the CI runner). The preflight never prompts, so on Rick's Mac, where capture isn't granted, they refuse or skip.
- One driver at a time: a second `hotbar-drive` that wants to drive refuses.

## Launch

1. Build the real app's Debug configuration. Debug is the only configuration that compiles the state log in:
   `xcodebuild -project Hotbar.xcodeproj -scheme Hotbar -configuration Debug -derivedDataPath build/DerivedData build`
   The app is `build/DerivedData/Build/Products/Debug/Hotbar.app` (`app.hotbar.Hotbar.debug`). `build/` is gitignored.
   Stand-in option: `~/AI/workspace/projects/hotbar_studio/03_build/spikes/s2_focus_spaces/make_app.sh` prints its app path.
2. Quit TextEdit and every other Hotbar build: release Hotbar, the S1 or S2 spikes, another Debug copy. Launch refuses if TextEdit or the same app is running, and `doctor` flags another `app.hotbar*` build holding ⌃⌥⌘H.
3. Launch the app and the TextEdit fixture:
   `.agents/skills/verify-hotbar/scripts/hd launch --app build/DerivedData/Build/Products/Debug/Hotbar.app --out <evidence dir>`

Ready means launch exited 0 and printed both pids. Before returning it waited for the app to create `<evidence dir>/state.jsonl`, for the app's Dock item, and for TextEdit's text area. Launch snapshots the Dock orientation, auto-hide, magnification, Stage Manager and **Click wallpaper to reveal desktop** settings before it starts anything. It opens TextEdit on a fresh untitled document (`-NSShowAppCentricOpenPanelInsteadOfUntitledFile NO`, `-ApplePersistenceIgnoreState YES`, nothing persisted), puts its window at (80, 140) at 720 × 460 on the main display, and starts the target with `HOTBAR_STATE_LOG=<evidence dir>/state.jsonl` and `HOTBAR_LIBRARY=<evidence dir>/library.json`, the three-page fixture library it writes first (features/icons.md). Before the target starts, launch saves the app's own preferences domain (its bundle ID: the ask card's state, the filter scope, window frames) in the session as `appDefaults` and empties it, so every run starts like a fresh Mac and the ask card can't show in a case that doesn't ask for it. Neither app is activated. The session (pids and snapshot) lives in `~/Library/Caches/hotbar-drive/session.json` and in `<evidence dir>/session.json`.

`hd run` without an open session launches by itself (pass `--app` and `--out`) and cleans up at the end.

### Relaunching on a library

The filling cases (J1 to J7) edit or break the library, so each runs on its own. The case writes `<evidence dir>/libraries/<case>/library.json` (J7 writes `libraries/J7-restored/` and `libraries/J7-newer/`), plus a backup or a broken file when it needs one. It then quits the target the session recorded (SIGTERM, then SIGKILL after 3 s) and opens the same app as a new instance with the same `HOTBAR_STATE_LOG` and `HOTBAR_LIBRARY` set to that file. It records the new pid as the target in both session files, waits until the app is ready and for the Dock item, and converges to the case's environment again. Ready is the launch's `hotkeys` line on M5 builds, whose warm-up never takes key, or the warm-up's `became_key` (then `resigned_key`) on builds before M5. A case can pass extra environment (`HOTBAR_TODAY_OFFSET`, `HOTBAR_FEEDBACK_URL`, `HOTBAR_REDUCE_MOTION`) and ask for an empty preferences domain first (M1, M2). A11 types into TextEdit while the relaunch is under way. The app keeps its backup and any file it sets aside in the same folder, and the evidence keeps them. When the case ends, pass or not, the runner rewrites `<evidence dir>/library.json` from the fixture and relaunches on it, so later cases see the three unedited pages. The relaunch posts nothing and doesn't wait on the guard. `steps.jsonl` records a `relaunch` step with both pids, the library and the state-log line it starts at. Page state, the Dock anchor and the notice start over at a relaunch, so within one `hd run` the page reset and the notice offset read only the lines after it. A later `hd run` reads the whole log (*Where to drive*).

## Doctor

`.agents/skills/verify-hotbar/scripts/hd doctor --app <app>`

Read-only. It prints JSON and exits 0 only when the instance is worth driving. It reports the permissions, each display (bounds, mode Hz, max FPS), the Dock (edge, auto-hide, magnification, which display hosts it, whether it is revealed), Stage Manager, the current Space per display, and HIDIdleTime. For the target it reports the running pids, whether this session started it, the `HOTBAR_STATE_LOG` path read from the process environment, whether the log exists, its event count and last event, and its Dock item frame. `problems` lists every reason not to drive: missing permission, target not running or not logging or not ours, a foreign TextEdit, another `app.hotbar*` build holding the shortcut, or a stale session left by a crash. Run it first whenever anything looks off.

## Drive

Whole checklist cases (ids from `features/`, the same as the S2 CHECKLIST):

```
.agents/skills/verify-hotbar/scripts/hd cases
.agents/skills/verify-hotbar/scripts/hd run A1 A3 B1            # idle-gated, uses the open session
.agents/skills/verify-hotbar/scripts/hd run all --immediate --app <app> --out <dir>
.agents/skills/verify-hotbar/scripts/hd run all --dry-run       # posts nothing
```

Before each case the runner converges to the case's environment: settings (from the snapshot, with the case's overrides), page menu and shelf closed, the app on page 1, TextEdit in or out of full screen, then TextEdit frontmost with the caret at the end of its text. A case passes only when every check passes. Checks pair app-side evidence (state-log lines) with outside evidence: the menu-bar app from LaunchServices (`lsappinfo`), keyboard focus and text from the AX tree, the shelf's window from `CGWindowListCopyWindowInfo` matched to the logged frame, and Spaces from SkyLight. `blocked` means the harness couldn't set the case up or a safety rule refused an action, and it always carries a reason. It is never a pass.

**Baseline page reset.** When the newest `show`, `hide` or `page` line since the target last launched names a page other than page 1's id and the shelf is closed, the runner presses ⌥⌘1, waits for `show` on page 1, presses ⌥⌘1 again and waits for `hide`. `steps.jsonl` records a `page-reset` step with both pages and the state-log lines it took. A reset that doesn't land blocks the case with the lines it saw. Builds without pages log no `page` field and skip it, so cases before the Pages feature run as they did before pages existed.

Primitives, for ad hoc driving with an open session:

```
hd key ctrl+opt+cmd+h            # also esc, return, ctrl+right, opt+cmd+2; --repeat N --interval S
hd type abc
hd click-dock                    # Dock item from the Dock's AX tree; reveals an auto-hidden Dock, then a real click
hd scroll --gesture -28 --steps 24   # trackpad swipe at the pointer; [--dx DX] [--interval S], negative DY goes to later pages
hd scroll --wheel -1             # mouse-wheel notches at the pointer, one line each; [--interval S]
hd reorder --pid N --from 0 --to 1   # drag cell 0 of that process's open shelf onto cell 1 (the bench; no state log needed)
hd click 400 300 [--double]      # CG global points, top-left origin of the main display
hd observe [--watch 5]           # frontmost, focus, the target's windows, Spaces, Dock, pointer
hd wait-idle --seconds 10
hd screenshot <dir>/screens/x    # x_d1.png per display, only when capture is already granted
hd run A1 --screenshots          # a PNG per observation in <evidence>/screens/ (CI)
```

`run` enforces four safety rules. Clicks land only on the shelf, Hotbar's menus (page menu, filter menu, a menu-bar menu), Hotbar's missing-app popover, Hotbar's Settings, Feedback and onboarding windows, Hotbar's menu-bar items, this run's TextEdit, the Dock, bare desktop, or Finder for C1. It checks the window under the point first, and refuses any point inside the shown Dock's icon list unless the click is meant for the Dock, since the Dock sits above every window. A menu must be a window of the target at menu level or above that isn't the shelf, the popover any window of the target that isn't the shelf, and Settings or Feedback a normal-level window of the target. A menu-bar click needs Hotbar frontmost and the system-wide hit test to name one of Hotbar's menu-bar items. B7's middle-button press lands only on bare desktop or the Dock's own background. Drags follow the same rule at both ends: a Finder drag starts only on a Finder window, and a drag lets go only on the shelf or, for a drag out, on this run's TextEdit, checked before the glide while nothing rides under the pointer there. Scroll events go only to the shelf: the runner puts the pointer on the middle of the grid and refuses unless the shelf's window is the top window there. Typing goes only to a key shelf, this run's TextEdit, or Hotbar's own windows (the open panel, Settings, Feedback) while Hotbar is frontmost and holds keyboard focus (⌘⇧G, Return, ⌘, and the recorder's combinations too). ⌘F goes only to a visible, key shelf. Esc goes only to a visible, key shelf, or to the page menu while it is on screen.

A drag is `mouseDown`, then `leftMouseDragged` steps 10 ms apart (about 50 ms each on the runner), rests with the button down and no events, so the app's dragging session sends its periodic updates, and `mouseUp`. Keys pressed with the button down go out like any other press. An abort releases the button where the drag left it.

`hd scroll --gesture DY` posts a began event, `--steps` changed events (default 12) of DY points down and `--dx` across, `--interval` seconds apart (default 0.016), then an ended event. Each is a continuous pixel scroll event with momentum phase 0. `hd scroll --wheel N` posts |N| one-line events with no phase, 0.3 s apart. Both post at the current pointer, behind the same guard and idle gate as `hd key`, and an abort mid-swipe posts a cancelled event.

`--dry-run` posts nothing and changes no setting. It still launches, finds targets, computes every click point (in `steps.jsonl`), runs the guard and records each check as planned. Confirm it skipped input by reading `summary.json` (`guard.own_events_seen` is 0) and `state.jsonl`, which gains no trigger, show or hide lines. M4's localhost listener starts even in a dry run; nothing connects to it.

## Evidence

The evidence directory (`--out`, default `~/Library/Logs/hotbar-drive/<time>`) survives cleanup. It holds:

- `state.jsonl`: the app's own log, the app-side evidence.
- `library.json`: the fixture library the app loaded.
- `libraries/<case>/` (J cases, J7 as `J7-restored/` and `J7-newer/`): the library a case relaunched on, as the app left it, with its `library.backup.json` and any `library-unreadable-<time>.json` it set aside.
- `steps.jsonl`: every action, outside observation and check, timestamped on the same clock as the state log (mach continuous ns).
- `cases/<ID>.json`: status, reason, each check with its detail, notes, and the state-log line range the case produced.
- `summary.json`: case statuses, guard stats, and the settings after the run against the snapshot.
- `cleanup.json`: what was closed and terminated, settings restored, the desktop removed if E1 or E2 added one (`desktop_removed`), and whether the Spaces and Dock display match the start.
- `textedit_final.txt`: TextEdit's text just before its document was discarded.
- `screens/` (with `--screenshots`, when capture is granted): `<case>_<n>_<observation>_d<display>.png`. Each capture runs alongside the case, so it can trail its observation by a fraction of a second. H4 also saves the shelf crops it reads as `H4_dots_<page-n or after-flip>.png`, with or without `--screenshots`.
- In CI also `doctor.json`. The job summary repeats the case table and the guard stats.

The stand-in also writes its own TSV to `s2_focus_spaces/data/s2_log_<time>.tsv`.

Proof standards: exercise the user path (the real shortcut, a real mouse-up on the Dock icon, a real click outside). Capture the action and the resulting state from both sides. Check side effects, meaning the letters that reach TextEdit and the app that launches, alongside what's visible. Z-order claims (B3) are window-server stacking, not pixels, even where screen capture is granted. Say so when you report them.

### State log contract (debug builds only)

With `HOTBAR_STATE_LOG=<path>` set, the app appends one JSON object per line on every event:

`{"t_ns": mach continuous ns, "event": "trigger"|"show"|"hide"|"press"|"label"|"launch"|"page"|"menu_opened"|"menu_closed"|"hand_back"|"became_key"|"resigned_key"|"app_activated"|"space_changed"|"screen_changed"|"drag_entered"|"drag_began"|"refused"|"add"|"move"|"remove"|"relink"|"drag_ended"|"adding_started"|"adding_ended"|"tray_drag_began"|"tray_drag_ended"|"tray_promise_failed"|"dock_icon"|"organize"|"saved"|"save_failed"|"missing"|"popover_opened"|"popover_closed"|"notice"|"notice_closed"|"picture_saved"|"search"|"search_closed"|"filter"|"filter_cleared"|"focus"|"ask_card"|"settings_opened"|"settings_closed"|"setting_changed"|"shortcut_recorded"|"hotkeys"|"login_item"|"feedback_opened"|"feedback_sent"|"feedback_closed"|"onboarding_opened"|"onboarding_step"|"onboarding_answer"|"onboarding_trial"|"onboarding_well"|"onboarding_closed"|"update_prompt_opened"|"update_prompt_closed", "trigger": "hotkey"|"dock"|"reopen_other"|"page_shortcut" (trigger/show), "reason": "esc"|"outside_click"|"same_trigger"|"launch"|"pointer_left"|"swallowed"|"settings"|"feedback"|"onboarding" (hide, or a swallowed reopen's trigger line), "app"|"missing"|"empty" (a right-click menu's menu_opened and menu_closed), "trackpad"|"wheel"|"menu"|"shortcut"|"drag" (page), "hide" (hand_back), "full"|"duplicate"|"read_only" (refused), "drag_out"|"remove" (remove), "use"|"locate" (relink, missing, popover_opened), "dropped"|"removed"|"cancelled"|"refused" (drag_ended), "restored"|"started_over"|"read_only"|"picture_copied"|"picture_failed" (notice), error text (save_failed), "app": bundle id (press, label, launch, hand_back, drag and edit lines, missing, popovers), "page": page id (show, hide, trigger, page; the page touched on drag_entered, drag_began, refused, add, remove, relink, missing; the destination of move), "index": cell (drag_began, add, move, remove, missing), "from": source page id (move), "path": app path (add, relink), the saved picture's (picture_saved) or the file a drag takes out of the tray (tray_drag_began), "panel_visible", "panel_key", "app_active", "frontmost": bundle id, "on_active_space", "screen": CGDirectDisplayID, "frame": Cocoa [x, y, w, h]}`

`press` is a mouse-down on an icon, `label` a name label drawn, and `launch` the launch request on mouse-up, written before its `hide`. `page` means the committed page changed, with the new page's id and reason `trackpad`, `wheel`, `menu`, `shortcut`, `drag` or `key` (Page Up or Page Down). `menu_opened` and `menu_closed` bracket the title's page menu, and the plain page's right-click menus with reason `app`, `missing` or `empty` (Add App…). `hide` `pointer_left` is Closes on Pointer leaves closing the shelf. `hand_back` means Hotbar handed focus back on a close: `app` is the app it activated, or `reason` is `hide` when it fell back to `NSApp.hide`. A page shortcut's `trigger` line has trigger `page_shortcut` and that page. Lines without an app or page omit the field.

M4 added the editing lines. `drag_entered` means an outside drag carrying an .app entered the shelf (the first app, the shown page). `drag_began` means an icon lifted after more than 5 pt with the button down (app, source page, source cell). `refused` is logged once each time the refusal or its page changes while a drag hovers a cell. `add`, `move` and `remove` are the edits, and `relink` names the new bundle ID and path with the clicked tile's page. `drag_ended` closes every drag over or from the shelf. `saved` follows each background write, within about 100 ms. `missing` marks a tile whose app isn't on disk, at launch or after a presence check, with reason `use` when exactly one other copy exists. `popover_opened` and `popover_closed` bracket the missing-app popover. `notice` is a launch-time load problem or the page's picture, copied or failed, and `notice_closed` its strip going: ×, Show File, a saved picture, the shelf closing, or another strip taking its place. `picture_saved` is Save… writing the picture to `path`. In a read-only run every edit, popover choice or drag out logs `refused` `read_only` instead.

1.0.3 added `adding_started`, with reason `empty_page`, `plus` or `drop`, and `adding_ended`, with reason `done`, `launch`, `page` or `close`, both with the shown page. On a close `adding_ended` comes before the `hide` ([Closes on](features/closes-on.md)).

M5 added these lines, with `reason` carrying the value and `index` a count or cell. `search`: reason the query, index the result count, on every text change; `search_closed`: `esc`, `close` or `clear`. `filter`: reason `<running|recently_used|not_used|category:Name>/<this_page|all_pages>`, index the count; `filter_cleared`: `x`, `esc` or `close`. `focus`: index the focused cell, reason `arrow` or `page`. `launch` gains reason `click`, `number`, `return` or `menu` (a right-click's Open). `ask_card`: `shown` (once per open that shows it), `star`, `feedback` or `close`. `settings_opened`: `gear` or `menu`; `settings_closed`. `setting_changed`: `opacity=0.88` (rounded to 0.01, once per slider release), `placement=dock:start|centre|end`, `placement=screen_centre`, `placement=free`, `global_shortcuts=false`, `number_keys=true`, `stay_open=standard|whilePointerInside|untilClicked`, `icon=tide`, `login=on`, `page_colorway=<page id>:tide`, `page_title=<page id>`, `page_added`, `page_removed`, `page_moved`, `companion_set`, `companion_removed`, `pages_organized=<count>`, `pages_organized_undone`. `shortcut_recorded`: reason the verdict (`available`, `invalid`, `hotbar`, `system`, `other_app`), page the target page (absent for the toggle), path the combination as shown (`⌥⌘1`), for every real combination the recorder receives; Esc and Delete log none. `hotkeys`: index the registered count, reason the failed combinations comma-separated (absent when none), at launch and whenever the registrations change. `login_item`: `enabled`, `requires_approval`, `not_found` or `not_registered`. `dock_icon`: the color the Dock icon took, only when it changes. `feedback_opened`: `ask_card`, `help` or `settings`; `feedback_sent`: `sent` or `failed`; `feedback_closed`.

Onboarding added seven lines, each with `reason` carrying the value. `onboarding_opened` and `onboarding_step`: the step shown (`welcome`, `shortcut`, `firstPage`, `icon`, `look`, `placement`, `login`, `done`); `onboarding_answer`: what the step wrote, as `shortcut_use=⌥⇧ Space` on Use, `shortcut=<shortcut>` or `shortcut=none` when the step is left, `first_page=<count>` or `skipped`, `pages=<count>` for the pages Organize made, `icon=<colourway>`, `opacity=<value>`, `placement=` with Settings' word (`dock:start`, `dock:centre`, `dock:end`, `screen_centre`, `free`), `stay_open=<standard|whilePointerInside|untilClicked>` or `login=on|off`; `onboarding_well`: `moved` (index the cell the app landed in) or `removed` (index the cell it left), with the app, for a drag in First page's well; `organize`: `read` when Continue on Pages starts reading, then `made:<mostUsed|allApps>:<usage|dock|everything>` (index the number of pages); `onboarding_trial`: `works` or `failed`; `onboarding_closed`: `done`, or `closed:<step>` for the red button partway. The shelf beside Look closes with `hide` reason `onboarding`.

File Tray logs `tray_drag_began` for each file a drag takes out (path), `tray_drag_ended` with reason `copy` or `none`, and `tray_promise_failed` with the error's domain and code. The update window logs `update_prompt_opened` with reason `setup`, `launch`, `updated` or `updated_question`, and `update_prompt_closed` with `on`, `off` or `done` ([Updates](features/updates.md)).

Readers ignore unknown fields. Never remove a field.

## Cleanup

`.agents/skills/verify-hotbar/scripts/hd cleanup`

Cleanup saves TextEdit's text to the evidence directory, then closes its documents through AX and answers "keep this new document?" with Delete, so nothing is saved. It sends SIGTERM (then SIGKILL after 3 s) only to the pids the session recorded. A case that can launch an app (A9, F3, H2, H3, H7 and J6) terminates any copy that appeared during the case as the case ends, and records a `terminate` step in `steps.jsonl`. Cleanup doesn't track those copies, so a run interrupted mid-case leaves one running. Cleanup removes the desktop a case added in Mission Control. It restores the settings snapshot: the Dock through its own CoreDock calls, with no Dock restart, and Stage Manager through its Control Center toggle. It puts the app's preferences domain back from the session (`app_defaults_restored` lists its keys). Then it writes `cleanup.json` and deletes the session. It never deletes evidence and is safe to run twice.

`hd restore` replays the snapshot only. Ctrl-C, SIGTERM and SIGHUP run the full cleanup. A crash (SIGSEGV, SIGABRT, SIGTRAP and the like) restores settings and terminates the pids from the signal handler and leaves the session file. `doctor` then reports it, and `hd cleanup` or the next `launch` finishes the job. Cases that switch desktops or move the Dock to another display put them back themselves. `cleanup.json` says whether they ended where they started.

## Helpers

- `scripts/hd <subcommand> [args]`: runs `hotbar-drive` and rebuilds it (`swift build -c release` in `Tools/HotbarDrive`) when a source is newer than the binary. `hd help` lists every subcommand.
- `hd fixture PATH [--pages N]`: writes the fixture library, for a bench or a manual launch with `HOTBAR_LIBRARY=PATH`. The default is the three pages `launch` writes. With `--pages N` every page after the third holds 24 apps (fewer on a sparse Mac) taken in turn from all the fixture's apps, so an app can repeat across pages but never within one.
- `hd reorder --pid N --from I --to J`: drags cell I of that process's open shelf onto cell J with real mouse events, behind the guard and idle gate. The shelf is the process's on-screen window 640 pt wide, and the cells use the cases' math, so it works on a Release build with no state log. The bench uses it before `hd idle`.
- `hd idle --pid N [--seconds S]`: CPU time, interrupt and package-idle wake-ups, and footprint of a process over S seconds, from `proc_pid_rusage`. Posts nothing. Exits 1 above 0.05% CPU or 1 wake-up a second (a display link left running costs at least 60).

## Stand-in versus the real app

Observed on Rick's Mac on 8 December 2026 (`hotbar_studio/03_build/spikes/s2_focus_spaces/RESULTS_E2E.md`). Placement produced the same frames in every Dock, display and anchor case. The differences:

1. **Build and bundle.** The real app is `app.hotbar.Hotbar.debug` (scheme `Hotbar`, Debug, ad-hoc signed). The stand-in is `S2FocusSpaces.app` (`app.hotbar.spike.s2`), built by `make_app.sh` in the studio repo.
2. **Debug-only log.** The real app compiles the state log into Debug only, so a Release build fails launch's state-log wait. The stand-in writes it from its release build.
3. **Show-line order.** The real app logs `show` before `makeKey`, and `became_key` follows about 2 ms later. The stand-in logs `show` with the panel already key. Checks read the open state, never the show line.
4. **Launch warm-up.** The stand-in makes its off-screen panel key for 0.3 s at launch and logs `became_key` and `resigned_key` with `app_active: true`. The real app did the same for 0.4 s at (-30000, -30000) before M5; from M5 its warm-up never takes key (A11) and the relaunch waits for its `hotkeys` line instead.
5. **Dock click while open.** The real app closes on the mouse-up (`hide` `outside_click`) and logs the Dock's reopen as `trigger` `swallowed`. The stand-in logs `hide` `same_trigger`. A6 and B1 accept both.
6. **The `screen` field while hidden.** The real app logs the panel's last screen (0 before the first show). The stand-in logs the screen under the pointer.
7. **Page and launch cases.** The stand-in has a fixed grid of 24 system apps (Safari first, 6 × 4 cells of 96 pt from (24, 52)) and ignores `HOTBAR_LIBRARY`. The real app shows the fixture library's pages under their titles, in cells of 96 pt from 32 pt in and 73 pt below the top (129 pt under a notice strip), and logs `press`, `label`, `launch`, `page`, the menu events and `hand_back`. A9, A10, H1 to H7 and J1 to J7 need the real app and report blocked on the stand-in.
8. **A2's proof.** Only the stand-in has the TSV `typed` line. On the real app, A2 rests on `panel_key` and TextEdit's unchanged text.
9. **Shared AppKit readings, not differences.** In both apps `app_active` is true while the panel is key, and `on_active_space` reads false right after a switch to another desktop. Both are notes, not pass conditions.
10. **Missing UI.** The stand-in has no pages, settings window, search, filter, ask card, Feedback, Closes on or menu, so A11 and the K, L, M and N cases report blocked on it. A real Settings or Feedback window changes whether closing the shelf hands focus back.
11. **Shortcut clash.** Both register ⌃⌥⌘H through Carbon, so never run both. `doctor` flags it.

## Maintenance

Feature work closes with a `/maintain-verification-skill` pass. That skill is part of pstack, vendored in `rickbarcellos/hotbar-studio` under `.claude/skills/maintain-verification-skill/`. Drive its live session on the GitHub runner through `e2e.yml`, not on Rick's Mac.

Between passes, `.github/workflows/verify-map.yml` fails a pull request that changes `Hotbar/` or `HotbarCore/Sources/` without touching this skill. A pull request whose change users can't observe passes once it has the label `map unaffected`.
