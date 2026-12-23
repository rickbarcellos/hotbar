# Publish a public release

[`.github/workflows/public-release.yml`](../../.github/workflows/public-release.yml) builds, signs, notarizes and publishes one Hotbar release from `main`. It stops after its first check unless Rick's account started it. It builds and signs without an approval, then waits for one approval from Rick before it publishes. Pushes and pull requests never run it.

## Before a run

- `main` holds the release. The Release configuration's `MARKETING_VERSION` is the version, such as `1.0`. Its `CURRENT_PROJECT_VERSION` is the build: 21 or later, and above the live build.
- `https://updates.gethotbar.app/appcast.xml` answers `404` before 1.0. After that it names the build this release replaces.
- No `v<version>` tag or release exists.
- The two environments are set up as below. **revision** reads these settings, except the secrets, and stops the run if they differ.

| Setting | `release` | `publish` |
|---|---|---|
| Used by | the build job | the publish job |
| Required reviewers | none | Rick only, with "Prevent self-review" off |
| Deployment branches | `main` only | `main` only |
| Administrators can bypass | no | no |
| Secrets | `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD`, `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `HOTBAR_UPDATE_KEY` | `R2_ENDPOINT`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` |

A reviewer on `release` also works. Each build then waits for an extra approval.

Never keep an R2 secret in `release`. With no reviewer there, any workflow on `main` can read that environment, so everything merged to `main` can reach the signing keys. The R2 secrets are what stop it from also replacing the live update. CI fails if another workflow uses an environment or a secret.

The workflow pins Rick's account, the `release` environment, the Developer ID team and leaf certificate, the update public key and its SHA-256, Sparkle 2.11.0 and the feed. `Tools/Updates/check_release_workflow.py` fails CI if any of them changes.

## Run it

1. **Start.** Run this, or open **Actions › Hotbar public release › Run workflow**, keep **main** and select **Run workflow**. The workflow has no inputs.

   ```sh
   gh workflow run public-release.yml -R rickbarcellos/hotbar --ref main
   ```
2. **revision** runs on Linux in about a minute. It checks the run, the commit, the version and build, the live feed, the tag and the environment settings. It writes plan P to the run's summary, under "Release plan P". Check its version, build and commit.
3. **build** runs on macOS, for at most 90 minutes:
   - It stages the app with the pinned key, signs it inside out with Developer ID, notarizes and staples it.
   - It does the same for the disk image, then checks the image as a release app.
   - It signs the ZIP and the feed with the update key.
   - It uploads `hotbar-release-<run ID>` and writes marker M, the hashes of every file, to the summary.
4. **Try it.** Rick downloads `hotbar-release-<run ID>` from the run's page and opens `Hotbar.dmg`. The summary shows its SHA-256. If someone else hands him the file, compare `shasum -a 256 Hotbar.dmg` with it first.
5. **Approve.** Rick selects **Review deployments**, ticks **publish** and selects **Approve and deploy**. No comment is needed. **Reject** ends the run and publishes nothing.
6. **publish** runs on Linux, in under 20 minutes:
   - It accepts only one approval of `publish`, from Rick, on this run.
   - It checks the artifact against M and the signed feed. Nothing is rebuilt or signed again.
   - It drafts the GitHub release `v<version>` with the DMG and `SHA256SUMS`.
   - It removes releases older than the one being replaced from R2, then uploads the ZIP, the archived feed and `Hotbar-<version>.dmg`.
   - It writes `appcast.xml` and checks it and the ZIP through the Worker.
   - It points `Hotbar.dmg` at the new image and publishes the GitHub release as latest.

## Start again

GitHub sometimes never assigns a Mac. The build job then ends as cancelled with "The job was not acquired by Runner of type hosted even after multiple attempts". Nothing was signed, so repeat step 1. It needs nothing from Rick.

After any other failure or a rejection, fix the cause and repeat step 1. Never use **Re-run jobs**: the workflow accepts only a run's first attempt. A new run makes new files, so Rick tries and approves those. Only one run is active at a time, so reject or cancel a run that waits for approval before you start another.

## Failures

A failed step prints one label:

- `FAIL gate:<reason>`
- `FAIL gate:HTTPError` in **revision**: GitHub has no `publish` environment, or didn't answer
- `FAIL revision:tag-exists`
- `FAIL apple:<prepare|keychain|profile|sign|submit|verify>`
- `FAIL update:sign`
- `FAIL publish:<prepare|live|exists|prune|upload|hosting|download>`
- `FAIL retire:<role>`

Steps that hold secrets send everything else to `/dev/null`. If publishing fails after the feed is written, the job restores the previous feed, or removes it for 1.0. `Hotbar.dmg` changes last, only after the hosted feed and ZIP match the signed files.
