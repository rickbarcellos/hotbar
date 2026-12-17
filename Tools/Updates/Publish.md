# Publish a public release

[`.github/workflows/public-release.yml`](../../.github/workflows/public-release.yml) builds, signs, notarizes and publishes one Hotbar release from `main`. It stops after its first check unless Rick started it, and it waits for two approvals from him on the `release` environment. Pushes and pull requests never run it.

## Before a run

- `main` holds the release. The Release configuration's `MARKETING_VERSION` is the version, such as `1.0`. Its `CURRENT_PROJECT_VERSION` is the build: 21 or later, and above the live build.
- `https://updates.gethotbar.app/appcast.xml` answers `404` before 1.0. After that it names the build this release replaces.
- No `v<version>` tag or release exists.
- The `release` environment has Rick as its only reviewer, allows only `main` and doesn't let admins bypass it. It holds `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD`, `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `HOTBAR_UPDATE_KEY`, `R2_ENDPOINT`, `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY`.

The workflow pins Rick's account, the `release` environment, the Developer ID team and leaf certificate, the update public key and its SHA-256, Sparkle 2.11.0 and the feed. `Tools/Updates/check_release_workflow.py` fails CI if any of them changes.

## Run it

1. **Start.** Rick opens **Actions › Hotbar public release › Run workflow**, keeps **main** and selects **Run workflow**. The workflow has no inputs.
2. **revision** runs on Linux in about a minute. It checks the run, the commit, the version and build, the live feed and the tag. It writes plan P to the run's summary, under "Plan P for the owner release decision".
3. **First approval.** The build job waits with "Review deployments". The crew checks out the run's commit and runs:

   ```sh
   python3 -IB Tools/Updates/propose.py release "$CHECKOUT" "$RUN_ID" "$PREVIOUS"
   ```

   `PREVIOUS` is `4` for 1.0, then the live build. The crew compares the printed P with the summary field by field and gives Rick the last line, `HB1 release <64 hex>`. Rick selects **Review deployments**, ticks **release**, pastes the line as the comment exactly and selects **Approve and deploy**.
4. **build** runs on macOS, for at most 90 minutes:
   - It accepts only that approval.
   - It stages the app with the pinned key, signs it inside out with Developer ID, notarizes and staples it.
   - It does the same for the disk image, then checks the image as a release app.
   - It signs the ZIP and the feed with the update key.
   - It uploads `hotbar-release-<run ID>` and writes marker M to the summary.
5. **Second approval.** The publish job waits on `release` again. The crew takes the build job ID from `gh api repos/rickbarcellos/hotbar/actions/runs/$RUN_ID/jobs` and the artifact ID from `…/runs/$RUN_ID/artifacts`. It downloads the artifact with `gh api repos/rickbarcellos/hotbar/actions/artifacts/$ARTIFACT_ID/zip > candidate.zip`, then runs:

   ```sh
   python3 -IB Tools/Updates/propose.py publish "$CHECKOUT" "$RUN_ID" "$PREVIOUS" "$BUILD_JOB_ID" "$ARTIFACT_ID" candidate.zip
   ```

   The crew checks the printed M against the summary and gives Rick `HB1 publish <64 hex>`. Rick approves **release** again with that comment.
6. **publish** runs on Linux, in under 20 minutes:
   - It checks the artifact against M and the signed feed.
   - It drafts the GitHub release `v<version>` with the DMG and `SHA256SUMS`.
   - It removes releases older than the one being replaced from R2, then uploads the ZIP, the archived feed and `Hotbar-<version>.dmg`.
   - It writes `appcast.xml` and checks it and the ZIP through the Worker.
   - It points `Hotbar.dmg` at the new image and publishes the GitHub release as latest.

The gates accept only the first attempt, Rick as the actor and these two exact comments. After any failure, a wrong comment or a rejection, start a new run. Its run ID changes both lines.

## Failures

A failed step prints one label:

- `FAIL gate:<reason>`
- `FAIL revision:tag-exists`
- `FAIL apple:<prepare|keychain|profile|sign|submit|verify>`
- `FAIL update:sign`
- `FAIL publish:<prepare|live|exists|prune|upload|hosting|download>`
- `FAIL retire:<role>`

Steps that hold secrets send everything else to `/dev/null`. If publishing fails after the feed is written, the job restores the previous feed, or removes it for 1.0. `Hotbar.dmg` changes last, only after the hosted feed and ZIP match the signed files.
