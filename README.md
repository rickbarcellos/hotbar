<p align="center">
  <a href="https://gethotbar.app">
    <img src="./.github/readme/icon-160.png" width="80" height="80" alt="Hotbar icon" />
  </a>
</p>

<h1 align="center">Hotbar</h1>

<p align="center">Every app, one flip away.</p>

<p align="center">
  <a href="https://github.com/rickbarcellos/hotbar/releases/latest"><strong>Download</strong></a> ·
  <a href="https://gethotbar.app">Website</a> ·
  <a href="https://gethotbar.app/changelog">Changelog</a> ·
  <a href="https://x.com/gethotbar">X</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./.github/readme/hero-dark.jpg" />
    <img src="./.github/readme/hero-light.jpg" width="100%" alt="The Hotbar shelf open above the Dock, showing the Everyday page" />
  </picture>
</p>

Hotbar for Mac keeps your apps on a shelf behind one Dock icon. Scroll to flip between pages.

## What you get

- **Pages.** Group your apps into pages of up to 24. Scroll or swipe on the shelf to flip.
- **Shortcuts.** One shortcut opens the shelf, and each page can have its own. No Accessibility access needed.
- **Colourways.** Eight icon colourways. Give each page its own colour.
- **Opacity.** Let your wallpaper show through.
- **Instant.** Kept ready, so it opens without a wait.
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
    <img src="./.github/readme/colourways-light.png" width="100%" alt="The Hotbar icon in eight colourways: Original, Ivory, Ink, Graphite, Frost, Tide, Fern and Ember" />
  </picture>
</p>

## Install

[Download Hotbar](https://github.com/rickbarcellos/hotbar/releases/latest), or use Homebrew:

```bash
brew install --cask rickbarcellos/tap/hotbar
```

### Requirements

- macOS 26 or later
- Apple silicon

## Privacy

No tracking, analytics or crash uploads. Hotbar goes online only for update checks you turn on and feedback you write and send.

It needs no special permissions. Scrolling on the Dock icon is optional and asks for Accessibility only if you turn it on.

## Build from source

You need Xcode 27 on macOS 26.6 or later.

```bash
git clone https://github.com/rickbarcellos/hotbar.git
```

Open `Hotbar.xcodeproj` in Xcode, choose the Hotbar scheme and run. The Debug build signs to run locally under its own bundle ID, so you don't need an Apple account or team. Updates are off in Debug.

The core logic lives in the `HotbarCore` Swift package. Run its tests with `swift test` in `HotbarCore/`, or through Xcode with `xcodebuild test -scheme Hotbar`.

## Contributing

Small, focused fixes are the easiest to review.

- Read [CONTRIBUTING.md](./CONTRIBUTING.md) before you open an issue or a pull request.
- Send feedback from Help › Send Feedback… in the app, or email [hello@gethotbar.app](mailto:hello@gethotbar.app).

## Trademarks and forks

The MIT license covers the source code only. The Hotbar name and icon are reserved; see [TRADEMARKS.md](./TRADEMARKS.md).

If you publish a fork or your own build, give it your own name and icon.

## License

[MIT](./LICENSE), © 2026 Richard Barcellos.
