<p align="center">
  <a href="https://gethotbar.app">
    <img src="./.github/readme/icon-160.png" width="80" height="80" alt="Hotbar icon" />
  </a>
</p>

<h1 align="center">Hotbar</h1>

<p align="center">Every app, one flip away.</p>

<p align="center">
  <a href="https://updates.gethotbar.app/Hotbar.dmg"><strong>Download</strong></a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="https://gethotbar.app/privacy">Privacy</a> ·
  <a href="https://x.com/gethotbar">X</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./.github/readme/hero-dark.jpg" />
    <img src="./.github/readme/hero-light.jpg" width="100%" alt="The Hotbar shelf open above the Dock, showing the Everyday page" />
  </picture>
</p>

Hotbar for Mac keeps your apps on a shelf behind one Dock icon. Click the icon or press your shortcut, then scroll or swipe to flip between pages.

## What's in Hotbar

- **Pages.** Drag apps from Finder onto the shelf. Each page holds up to 24 apps.
- **Organize.** Hotbar can suggest pages from the apps you use most, or sort all your apps into pages. It's in setup and in **Settings › Pages › Organize…**. It works on your Mac and nothing is sent to us.
- **Copy Picture.** Click a page's name and choose **Copy Picture**, then paste the picture into a post or message. **Save…** saves it as a file.
- **Shortcuts.** One optional shortcut opens the shelf, and each page can have its own.
- **Companion pages.** Pair an app with a page in **Settings › Pages**. When that app is in front, the shelf shortcut opens its page. Finder can have one too.
- **Search.** Start typing on the open shelf to search every page. Press ⌘F to show only running apps.
- **Number keys.** Turn them on to open an app by its number.
- **File Tray.** Drop files or folders on Hotbar's Dock icon, or open the shelf while you drag and let go anywhere on it. On the Dock icon, let go as soon as the file is over it. If you wait, macOS may show its own window view instead; press Esc and try again. Add more from other folders. Then drag copies out: the whole pile at once, or one file from its list. They can be of any size, also from an external drive or a cloud folder once they're downloaded. The originals stay where they were. **Open File Tray** in the Dock icon's menu shows an empty tray to fill.
- **Colorways.** Eight icon colorways. Give each page its own color.
- **Opacity.** Let your wallpaper show through.
- **Languages.** English and Brazilian Portuguese.
- **Speed.** Hotbar keeps the shelf ready between clicks.
- **Native.** Swift, AppKit and Core Animation. No web views.
- **Open.** MIT licensed. Fork it under your own name (see [Trademarks and forks](#trademarks-and-forks)).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./.github/readme/pages-dark.jpg" />
    <img src="./.github/readme/pages-light.jpg" width="100%" alt="Four pages, Everyday, Dev, Work and Setup, with a few apps on each" />
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./.github/readme/colourways-dark.png" />
    <img src="./.github/readme/colourways-light.png" width="100%" alt="The Hotbar icon in eight colorways: Original, Ivory, Ink, Graphite, Frost, Tide, Fern and Ember" />
  </picture>
</p>

## Install

Download [Hotbar.dmg](https://updates.gethotbar.app/Hotbar.dmg), open it and drag Hotbar to Applications.

Or install it with Homebrew:

```bash
brew install --cask gethotbar/tap/hotbar
```

If you used a Hotbar beta, install from the disk image once. The betas can't update themselves.

### Requirements

- macOS 26 or later
- A Mac with Apple silicon

### Language

Hotbar follows your Mac's language. To choose one for Hotbar only, open **System Settings › General › Language & Region › Applications**, then quit and reopen Hotbar.

## Updates

Update checks are opt-in. Choose **Hotbar › Check for Updates…**, or turn on **Check for updates automatically** in **Settings › General** for a daily check. It starts off. Nothing installs until you choose **Install and Relaunch**.

## Privacy

No tracking, analytics or identifiers. Hotbar goes online only for update checks you ask for or turn on, and feedback you write and send. An update check sends no system profile. See the [privacy page](https://gethotbar.app/privacy).

Shortcuts and Companion pages work without Accessibility access. Companion pages check which app is in front only when the shelf shortcut opens the shelf. Pairings stay on your Mac.

## Build from source

You need Xcode 27 on macOS 26.6 or later.

```bash
git clone https://github.com/rickbarcellos/hotbar.git
cd hotbar
open Hotbar.xcodeproj
```

In Xcode, choose the **Hotbar** scheme and press ⌘R. The Debug build signs to run locally under its own bundle ID, so you don't need an Apple account or team. It has no updater.

The core logic lives in the `HotbarCore` Swift package. To test it, run `swift test --package-path HotbarCore` from the repository root.

## Contributing

Small, focused fixes are the easiest to review.

- Read [CONTRIBUTING.md](./CONTRIBUTING.md) before you open an issue or a pull request.
- Send feedback from **Help › Send Feedback…** in the app, or email [hello@gethotbar.app](mailto:hello@gethotbar.app).

## Trademarks and forks

The MIT license covers the source code only. The Hotbar name and icon are reserved; see [TRADEMARKS.md](./TRADEMARKS.md).

If you publish a fork or your own build, give it your own name and icon.

## License

[MIT](./LICENSE), © 2026 Hotbar.
