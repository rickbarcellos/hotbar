# Contributing

Thanks for helping with Hotbar. Small, focused changes are the easiest to review.

## Before you start

- Report a bug or share an idea from Help › Send Feedback… in the app, or open an issue.
- For anything larger than a small fix, open an issue first so we can agree on the approach.

## Build and test

- Xcode 27 on macOS 26.6 or later.
- The Debug build signs to run locally under its own bundle ID, so you don't need an Apple account or team. Updates are off in Debug.
- The core logic lives in the `HotbarCore` Swift package. Run `swift test`, and add tests for any behaviour you change.
- `swift format lint` must pass.

## Ground rules

- No new dependencies without a written reason in the pull request.
- Opening the shelf does no extra work: no disk, image decoding, LaunchServices or network on that path.
- No tracking or analytics, ever.

By contributing, you agree that your work is licensed under the [MIT License](./LICENSE).
