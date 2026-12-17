# App language

Hotbar uses the Mac's preferred languages or the per-app override in System Settings › General › Language & Region › Applications. The app bundles English and Brazilian Portuguese. English is the development language. Quit and reopen after changing the selection.

## Sub-features

- `R1` completes the eight setup steps in Brazilian Portuguese with ⌥⇧ Espaço, checks the saved choices, then relaunches in Portuguese and opens the saved page with that shortcut.
- `R2` puts German first and Portuguese second, launches Calculator from the shelf, then checks Ajustes › Geral, the Opinião form without sending, and Atalhos.
- `R3` pairs TextEdit with Estudo through Vincular… in Portuguese. Show shelf opens Estudo and the first page's shortcut opens its own page in Portuguese, English, Japanese (the English fallback) and Portuguese again, and the library file stays byte for byte the same.
- `R4` opens an existing English library with TextEdit paired to its second page in Portuguese, then in Japanese. Show shelf opens the paired page in both, and the file stays byte for byte the same.
- O1 and O2 cover setup and K3 to K7 cover shortcuts and pairing in English. They find controls by their English accessibility labels.

## How to get to it (user POV)

1. Choose Português (Brasil) for Hotbar. Check for “Começar” on a fresh launch. Complete setup, including the recommended shortcut, and verify “Espaço” on its key cap. Skip the first page in a second fresh profile and check for “Sem título”.
2. In Ajustes › Páginas, add a page and name it “Settings”. Pair an app using “Vincular…”. With the shelf closed and that app in front, press the shelf shortcut and check that the paired page opens. Verify that clearing, recording, and replacing shortcuts still work.
3. Check the app and page menus, a missing app, the login approval row, filters, empty results, the search field, the feedback form without sending, and VoiceOver labels. Check the one-line controls at the smallest supported size.
4. Quit and reopen in English on the same fixture. Verify the saved title, app order, shortcuts, and pairing. A new page should be “Untitled”. Reopen in Portuguese and check the same data.

## Driving it with hotbar-drive

R1 to R4 run only on a GitHub-hosted runner, against the Debug app (`app.hotbar.Hotbar.debug`) with screenshots off. Anywhere else, with screenshots on or in a dry run, each R case reports `blocked`. Start E2E with cases `R1 R2 R3 R4` and screenshots off, or with `languages`, which runs them through `Tools/Distribution/check-candidate.sh` with encrypted window captures and only from the `beta-localization-check` branch. Check that each case passed, not just that the job finished. The cases check the translated controls, the state log and the saved library. R3 and R4 also compare the library bytes across launches.

For the English side, run `hd run O1 O2 K3 K4 K5 K7 --immediate` and confirm the setup choices and shortcut targets in the state log and on disk. A green English run does not verify Portuguese.

## Gotchas

The driver sets each launch's preferred languages itself. It does not use the System Settings picker, so check that by hand. Finder owns the mounted window and macOS owns the security prompts. Check them separately from the app's language. Saved page titles belong to the user and do not change when the language changes.
