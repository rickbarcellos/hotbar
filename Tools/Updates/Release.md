# Stage an HTTPS update pair

This is an inactive build path, not a publication job. A normal Debug or Release build has no updater. The [loopback rehearsal](./README.md) uses a different flag, feed, disclosure and consent preference. Never distribute it. Builds 3 and 4 cannot self-update. The first updater-enabled version needs a manual installation.

## Before staging

Use Python 3, Xcode 27.2 and an Apple silicon Mac. Start from an approved source tree. The protected build owner must supply the approved inputs independently of the files being validated. Use a fresh output directory outside the checkout. This tool takes no private material, never signs and never contacts the feed.

| Input | Required value |
|---|---|
| `SPARKLE_ZIP` | Official Sparkle 2.11.0 SPM ZIP, SHA-256 `f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15` |
| `PUBLIC` | File containing one canonical base64 Ed25519 public key |
| `KEY_SHA256` | Separately approved lowercase SHA-256 of the 32 decoded public bytes, not of the text file |
| `FEED` | Explicitly approved URL. The only planned value accepted is `https://updates.gethotbar.app/appcast.xml`. No default. |
| `A`, `B` | Two approved `0.1.0` build numbers, decimal integers without leading zeros, `4 < A < B <= 9999` |

Run from the repository root with absolute paths. `stage` sets `HOTBAR_UPDATE_RELEASE`, builds both unsigned apps, adds the pinned arm64 framework, notices and bilingual tables, and verifies both layouts. It rejects absent or inconsistent inputs instead of using rehearsal defaults. Do not launch these outputs.

```bash
tool=Tools/Updates/release.py
identity=("$PUBLIC" "$KEY_SHA256" "$FEED")
python3 -IB "$tool" stage "$SPARKLE_ZIP" "${identity[@]}" "$A" "$B" "$OUTPUT"
```

## Signing boundary

Hand off `$OUTPUT/$A/Hotbar.app` and `$OUTPUT/$B/Hotbar.app` to the separately approved protected process. Require the same Developer ID team, nested code signed inside out, appropriate entitlements, hardened runtime, timestamps, notarization and stapling. Repackage after stapling. Keep the first app separate from the second app's ZIP. The ZIP must contain one top-level `Hotbar.app` with preserved symlinks and metadata.

Set `FIRST` and `SECOND` to the apps extracted from the final artifacts. On a connected checker use the independently approved `TEAM` and the exact source tree. Require both Apple acceptance records and distribution assessments as well as these checks:

```bash
python3 -IB "$tool" verify "$FIRST" "${identity[@]}" "$A" "$TEAM"
python3 -IB "$tool" verify "$SECOND" "${identity[@]}" "$B" "$TEAM"
```

The signer supplies the final B archive `ZIP`, approved SHA-256 `ZIP_SHA256`, and its detached base64 Ed25519 signature `SIG`. Prepare one canonical XML item. The signer signs `XML` last with Sparkle's signing-warning insertion disabled. Never edit it afterward.

```bash
pair=("${identity[@]}" "$A" "$B" "$ZIP" "$ZIP_SHA256" "$SIG" "$XML")
python3 -IB "$tool" prepare "${pair[@]}"
```

After the separate XML signature step:

```bash
python3 -IB "$tool" verify-feed "${pair[@]}"
```

`verify-feed` rechecks the approved ZIP hash, both signatures and exact XML. It checks B's bundle `app.hotbar.Hotbar`, key, configuration, version and archive entries. It does **not** authenticate A, verify Developer ID or prove who approved the inputs. Keep the source, tool and artifact hashes, public fingerprint, team and run identity in a separate approved record.

## Hosting gate

The only supported enclosure is a direct HTTPS response at the feed origin, `/Hotbar-<B>.zip`. Explicitly approve and test this route before any release. No public host is assumed live. No cookies, analytics, query parameters, redirects or third-party download links. No release notes, deltas, package updates or key rotation.

Sparkle 2.11.0 uses `item.fileURL` for the initial download. Its default URL session can follow redirects. Its delegate has no veto for every redirected request. Exact initial URLs and signatures are not a redirect firewall. Require direct responses for both assets, monitor the hosting policy and stop if that cannot be guaranteed.

Only after separate network approval, an independent operator must observe both exact URLs with redirect following off, hash the actual response bodies and retain a trusted JSON receipt. Use an array in feed then ZIP order. Each object has `url` (requested URL), `status` (200), `redirects` (0), `location` (false, no Location header), `setsCookie` (false), and `sha256` (lowercase hex). Do not record request headers or identifiers. This command compares evidence offline. It cannot establish that a capture happened or that future responses will match.

```bash
python3 -IB "$tool" check-hosting "${pair[@]}" "$RECEIPT"
```

Do not ship until a real replacement and restart have been observed, library and language checks pass, and hosting, privacy copy and distribution are approved. Keep the feed URL stable after first release. Moving providers behind the same URL is different from changing the URL embedded in installed copies.
