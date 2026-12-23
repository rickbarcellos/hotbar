# Rehearse an opt-in Hotbar update

For the separate, inactive HTTPS configuration, see [Release.md](./Release.md). Do not point a rehearsal copy at an external server. Neither updater build is part of a normal Xcode build.

These are private test copies, never distribution builds. Neither build 3 nor build 4 can update itself. Use a disposable Apple silicon Mac, Xcode 27.2 and an empty test account. Never run this alongside another Hotbar. The two test apps use the same bundle ID and library location as Release.

## Check the dependency

Sparkle handles signed updates, the running app's replacement and relaunch. The normal Xcode project does not resolve, link or embed it. The rehearsal uses the official [2.11.0 binary package](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0) because this version supports binding signed feeds to a bundle ID and disabling package updates and key rotation before extraction. Its macOS 12 minimum and arm64 slice support Hotbar's macOS 26 floor. Keep its full `LICENSE`, including the bundled code notices.

Run these from the repo root. Use absolute paths in a fresh work directory. Supply the SPM ZIP and corresponding upstream source directory, not an installed framework. The test uses the public signature fixture in Sparkle's test suite. On Linux it requires OpenSSL 3. On macOS it uses CryptoKit.

```bash
shasum -a 256 "$SPARKLE_ZIP"
# f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15
git -C "$SPARKLE_SOURCE" rev-parse HEAD
# bef2743ccad93e1c04e70c44cd80252d90d2637f
python3 -IB Tools/Updates/test_rehearsal.py "$SPARKLE_ZIP" "$SPARKLE_SOURCE"
swift test --package-path HotbarCore
```

## Compile without signing

`PUBLIC` is a file with only the separately verified base64 public Ed25519 value for this test. Never pass a private key. `A` and `B` are disposable integer fixture versions, with `4 < A < B`. They are not release reservations. Use `WORK` outside the repository.

```bash
tool=Tools/Updates/rehearsal.py
python3 -I "$tool" stage "$SPARKLE_ZIP" "$PUBLIC" "$A" "$B" "$WORK/pair"
```

The command checks the archive hash, builds Release twice with signing disabled, embeds the arm64 framework, notices and update strings, and validates each layout. Each copy must include the File Tray and match all 265 app and 21 update strings per language. Only this staging command and e2e.yml's `updater` Debug build set `HOTBAR_UPDATE_REHEARSAL`. That Debug build has none of the updater's Info.plist keys, so it never checks. Only these copies allow cleartext HTTP to `127.0.0.1`. Do not run the staged apps or send them anywhere.

## Verify approved test copies

Stop until a separate signing owner has approval. No signing or Apple submission runs here. The owner must sign each app inside out with the same approved Developer ID Application identity, hardened runtime and secure timestamps. Sign `Versions/B`'s Autoupdate, Updater.app, Downloader.xpc and Installer.xpc before Sparkle.framework and then Hotbar.app. Preserve required nested entitlements. Never sign with `--deep`. Verify, notarize and staple each final app before packaging. Keep Gatekeeper enabled.

Set `FIRST` and `SECOND` to the two verified `Hotbar.app` paths and `TEAM` to the independently approved identifier. Use the second app only for the ZIP. Check the extracted copy as well.

```bash
python3 -I "$tool" verify "$FIRST" "$PUBLIC" "$A" "$TEAM"
python3 -I "$tool" verify "$SECOND" "$PUBLIC" "$B" "$TEAM"
ditto -c -k --keepParent "$SECOND" "$WORK/Hotbar.zip"
ditto -x -k "$WORK/Hotbar.zip" "$WORK/unpacked"
python3 -I "$tool" verify "$WORK/unpacked/Hotbar.app" "$PUBLIC" "$B" "$TEAM"
shasum -a 256 "$WORK/Hotbar.zip"
```

The signing owner records and approves the ZIP hash independently as `DIGEST`. They sign the final ZIP with Sparkle's `sign_update -p --ed-key-file -` in the protected environment and save only its base64 signature in `Hotbar.sig`. Never read keys from the test account or put them in logs, files or arguments.

```bash
pair=("$PUBLIC" "$A" "$B" "$WORK/Hotbar.zip" "$DIGEST" "$WORK/Hotbar.sig" "$WORK/appcast.xml")
python3 -I "$tool" prepare "${pair[@]}"
```

Sign `appcast.xml` last with `sign_update --disable-signing-warning --ed-key-file -` under the same approval. The verifier requires the exact generated XML followed by Sparkle's signature block. No other items, URLs or notes are accepted.

```bash
python3 -I "$tool" verify-feed "${pair[@]}"
python3 -I "$tool" serve "${pair[@]}"
```

## Exercise the private pair

1. Disconnect the test VM's external networking. Disable proxies in the disposable environment. Start the verified server before opening Hotbar and leave it running until after quit. Stop if the port is occupied. Sparkle's downloader can follow redirects. The fixed server never redirects and serves only the checked bytes. Do not substitute a generic file server.
2. Manually copy the first app into an empty, user-writable `~/Applications` folder. Keep other copies outside the test VM. Run the following checks in fresh snapshots for English and Brazilian Portuguese. Use the per-app language preference, not a machine-wide change.
3. **U1.** Launch twice, finish setup, answer the update question with **Not Now**, visit General and leave the switch off. Expect no GETs or other prompts. Use the app menu for one check. Expect one `/appcast.xml` GET and an inline offer. Click **Not Now**. Expect no ZIP download. Repeat using the button and close Settings while checking. Reopen and retry. Relaunch with the switch off. Expect no unsolicited GETs.
4. **U2.** On a fresh snapshot, turn on automatic checking. Wait for a scheduled check. With another app frontmost, open and close the shelf. Check that the other app keeps focus. Expect one feed GET, no notification, activation or ZIP. Open General to read the available build. Turn off checks and relaunch. Confirm the switch stays off and no request occurs through the next due interval. One manual check must still work without re-enabling automatic checks.
5. **U3.** Create two named pages, reorder apps and pages, pair TextEdit, set shortcuts, choose a colorway, and record preferences. Quit, save a copy of `~/Library/Application Support/Hotbar/library.json`, then reopen. Park a generated file, hide the card and check manually. Expect the inline tray message, a disabled **Install and Relaunch** and no ZIP. Decline and reopen the shelf to confirm the file remains. Check again. Finish the copy and verify the original and destination. The button should become available without downloading anything. Only an explicit **Install and Relaunch** should request `/Hotbar.zip`. The tray must refuse new offers during installation. Do not quit during the accepted install. Check the running process changed and the path stayed the same. Run `verify` on the installed app for `B`. Compare the saved library byte for byte and exercise the shortcuts, pairing, page order and preferences. Verify the tray is empty and can copy another fixture. Confirm no unexpected permission prompt. Check against the same feed again. Expect no offer or ZIP.
6. Verify the negative cases on copies. Change one byte in the XML and then in the ZIP separately. `verify-feed` must reject each before serving. An old or equal `B` must also fail. To test Sparkle itself, use a separately authorized isolated negative fixture, not a bypass in the server. Never weaken normal release verification to make these apps pass.
7. Quit Hotbar, stop the server with Ctrl-C and discard the VM. Keep only synthetic results.

For step 5, keep the guest offline. Check the installed app's code and Gatekeeper locally. Full `verify` includes `stapler validate`, which can require internet access. Run that step on a separate connected verification Mac without credentials. Transfer just the installed app, preserving signed contents, links, modes, metadata and ticket. Compare it to the verified second app before checking it. Do not launch it on the checker. If the transfer or verification fails, the result is incomplete. The server prints completed GETs, not a count of all attempted requests.
