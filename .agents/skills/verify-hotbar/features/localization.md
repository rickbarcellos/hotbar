# App language

Hotbar uses the Mac's preferred languages or the per-app override in System Settings › General › Language & Region › Applications. The app bundles English and Brazilian Portuguese. English is the development language. Quit and reopen after changing the selection.

## Sub-features

- O1 and O2 cover setup. K3, K4, K5 and K7 cover shortcuts and pairing. The existing driver cases identify controls by their English accessibility labels.
- Switching languages and Portuguese accessibility labels need native checks in both languages.

## How to get to it (user POV)

1. Choose Português (Brasil) for Hotbar. Check for “Começar” on a fresh launch. Complete setup, including the recommended shortcut, and verify “Espaço” on its key cap. Skip the first page in a second fresh profile and check for “Sem título”.
2. In Ajustes › Páginas, add a page and name it “Settings”. Pair an app using “Vincular…”. Check that its shortcut opens this page. Verify that clearing, recording, and replacing shortcuts still work.
3. Check the app and page menus, a missing app, the login approval row, filters, empty results, the search field, the feedback form without sending, and VoiceOver labels. Check the one-line controls at the smallest supported size.
4. Quit and reopen in English on the same fixture. Verify the saved title, app order, shortcuts, and pairing. A new page should be “Untitled”. Reopen in Portuguese and check the same data.

## Driving it with hotbar-drive

On a disposable Mac with an English Debug session, run `hd run O1 O2 K3 K4 K5 K7 --immediate`. Confirm the setup choices and shortcut targets in the state log and on disk. Use a fresh profile for Portuguese setup and inspect the real controls and saved pages. A green English run does not verify Portuguese.

## Gotchas

Finder owns the mounted window and macOS owns the security prompts. Check them separately from the app's language. Saved page titles belong to the user and do not change when the language changes.
