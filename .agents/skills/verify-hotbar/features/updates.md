# Updates

Only the public release, staged with `HOTBAR_UPDATE_RELEASE` by the public release workflow, and the loopback rehearsal copies have update controls. A Debug or plain Release build from Xcode has none. Checking automatically starts off. Rehearsal consent never enables public checks. A manual check shows its result in Settings without changing the switch. A background check can show availability there, but cannot open a window, download the app or install it. Only **Install and Relaunch** accepts an offer.

## Sub-features

- U1 (manual): fresh launch, relaunch, a one-time check, Not Now, and closing Settings during a check.
- U2 (manual): automatic checks, disabling them, and relaunching with them off.
- U3 (manual): a signed upgrade, saved library and preferences, altered feed or payload, and older builds.
- U4 (manual): pending, hidden or copying files block installation. A canceled drag keeps the file. Finishing or clearing only enables the button. An accepted installation blocks new offers until cancellation, failure or exit.

## How to get to it (user POV)

- Choose **Hotbar › Check for Updates…** or open **Settings › General**. In Brazilian Portuguese, use **Buscar Atualizações…** in the Hotbar menu or **Ajustes › Geral**.
- Turn on **Check for updates automatically** only to allow daily checks. Turn it off to stop future checks. A check already sent cannot be recalled.
- **Cancel** stops a pending check or a download before extraction. Retry with **Check for Updates…**. Closing Settings dismisses a pending offer, not an accepted installation.
- If File Tray is in use, finish the transfer or open the shelf and choose **Clear**. Choose **Install and Relaunch** again. **Hide** leaves the file in the tray.

## Driving it with hotbar-drive

Use an authorized disposable Mac. No real library, default account, public feed or personal desktop. On a normal Debug build, `.agents/skills/verify-hotbar/scripts/hd run A1 A5 K1 K2 K7 --immediate --app <debug-app> --out <fresh-dir>` covers focus, Settings and Companion routing, not U1 to U3. R2 to R4 add the Portuguese Settings and Companion checks, but they run only on a GitHub-hosted runner with screenshots off ([App language](./localization.md)), and window captures need separate approval. Check a plain Release with `Tools/Distribution/verify-app.sh <app>`: it reads the version and build from the project, compares both string tables with the source and requires no updater. `verify-app.sh <app> release` requires Sparkle and the HTTPS feed and fails if the rehearsal key is present. Check the solid [File Tray](./file-tray.md) by hand. Do not modify the script for rehearsals.

For U1 to U3 use the separate [rehearsal](../../../../Tools/Updates/README.md) steps. The existing driver resets preferences and does not follow an in-place relaunch. Do not pass the rehearsal app to it. Observe the running build, focus, the actual loopback GETs and the saved library before and after.

For U4 repeat the manual offer in each language with a generated file. Check the disabled button and inline explanation without a filename. Try Hide, cancel a drag, then finish copying. Expect no ZIP request until you press the enabled button. During installation another file must not enter the tray. On a separate simulated cancellation or failure, a fresh drag must work again.

## Gotchas

Builds 3 and 4 have no updater, so 1.0 (build 21) replaces them only by a manual installation. Install the first rehearsal build by hand. Never distribute either loopback copy, and keep the signed ZIP distinct from the initial installation. Finish transfers and empty the tray before restarting. A hidden card is not saved across launches. The [HTTPS build contract](../../../../Tools/Updates/Release.md) is separate. Its checks do not authorize public requests or a release; only [Publish.md](../../../../Tools/Updates/Publish.md) publishes one.
