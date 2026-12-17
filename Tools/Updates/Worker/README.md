# Serve updates from R2 through a Worker

`worker.js` serves Hotbar's update feed and downloads at `https://updates.gethotbar.app` from the private R2 bucket `hotbar-updates`. The bucket has no public access: no `r2.dev` URL and no custom domain. This Worker is the only way in. It reads objects through its `UPDATES` binding and never writes.

| Path | Content-Type | Cache-Control |
|---|---|---|
| `/appcast.xml` | `application/xml; charset=utf-8` | `no-cache` |
| `/Hotbar-<BUILD>.zip` | `application/zip` | `public, max-age=31536000, immutable` |
| `/Hotbar.dmg` | `application/x-apple-diskimage` | `no-cache` |
| `/Hotbar-<VERSION>.dmg` | `application/x-apple-diskimage` | `public, max-age=31536000, immutable` |

- Each file is a direct `200` with `ETag`, `Last-Modified`, `Content-Length` and `X-Content-Type-Options: nosniff`. The headers come from the path, not from upload metadata.
- Every other path is `404` without reading the bucket. So is a listed path whose object doesn't exist. Methods other than `GET` and `HEAD` get `405`.
- A single byte range gets `206`, or `416` when no requested byte exists. Multiple ranges or malformed ranges get the whole file. `If-Range` resumes only with the current strong ETag. `If-None-Match` and `If-Modified-Since` give `304`; `If-Match` and `If-Unmodified-Since` give `412`.
- A ranged read is pinned to the ETag it checked. If the object changes in between, the answer is `503` with `Retry-After: 1`, never bytes from two files.
- No redirects, cookies, query parameters, logging or analytics. Errors are `no-store`.

## Cost bound

The account stays on Workers Free, which allows 100,000 requests a day across the account and never bills per request. Each request makes at most two R2 reads (Class B): one `get`, or `head` then `get` for a range. That caps reads at 6.2 million a month, under R2's free 10 million. Unknown paths make no read. Egress is free. The bucket keeps two releases, so storage stays far under the free 10 GB-month.

## Check it

```sh
node --test Tools/Updates/Worker/worker.test.mjs
```

The tests run on Node 22 or later with no dependencies. CI runs them on every pull request.

## Deploy without Wrangler

Use a short-lived API token that has **Workers Scripts Write** on the account. All three calls accept it. Set `ACCOUNT_ID` and `ZONE_ID` (gethotbar.app), and `CF_API_TOKEN` from a password manager, not a file. Run from this directory.

```sh
api="https://api.cloudflare.com/client/v4/accounts/$ACCOUNT_ID/workers"
auth=(-H "Authorization: Bearer $CF_API_TOKEN")

# 1. Upload the module with its R2 binding, and observability, Logpush and tails off.
curl -sS -X PUT "$api/scripts/hotbar-updates" "${auth[@]}" \
  -F "metadata=@metadata.json;type=application/json" \
  -F "worker.js=@worker.js;type=application/javascript+module"

# 2. Turn off workers.dev and preview URLs.
curl -sS -X POST "$api/scripts/hotbar-updates/subdomain" "${auth[@]}" \
  -H "Content-Type: application/json" --data '{"enabled":false,"previews_enabled":false}'

# 3. Attach updates.gethotbar.app as a Custom Domain. Cloudflare creates the DNS record and certificate.
curl -sS -X PUT "$api/domains" "${auth[@]}" -H "Content-Type: application/json" \
  --data "{\"hostname\":\"updates.gethotbar.app\",\"service\":\"hotbar-updates\",\"zone_id\":\"$ZONE_ID\"}"
```

Cloudflare recommends a Custom Domain when the Worker is the origin. A route `updates.gethotbar.app/*` also works (`POST /zones/$ZONE_ID/workers/routes` with `{"pattern":"updates.gethotbar.app/*","script":"hotbar-updates"}`, which needs **Workers Routes Write**). A route also needs a proxied DNS record for `updates` that points nowhere, and its request-limit failure mode should fail closed.

New Workers start with observability on. Confirm that the upload turned it off. `GET $api/scripts/hotbar-updates/script-settings` must show `observability.enabled: false`, `logpush: false` and no tail consumers. `GET $api/scripts/hotbar-updates/subdomain` must show both flags `false`. Then, with the bucket still empty:

```sh
for path in appcast.xml Hotbar-21.zip Hotbar.dmg Hotbar-1.0.dmg robots.txt; do
  curl -sS --max-redirs 0 -o /dev/null -w "%{http_code} $path\n" "https://updates.gethotbar.app/$path"
done
```

Expect `404` for each. The release workflow depends on that `404` for `/appcast.xml` before 1.0.

## Upload token for the release workflow

The workflow uploads with the S3 API. It never uses a Cloudflare API token. Create the token in **R2 > Manage API tokens > Create Account API token**:

- **Permissions:** Object Read & Write.
- **Specify bucket(s):** Apply to specific buckets only, `hotbar-updates`.
- **Client IP filtering:** none, because GitHub-hosted runner addresses change.

Through the API, this is the permission group `Workers R2 Storage Bucket Item Write` on the resource `com.cloudflare.edge.r2.bucket.<ACCOUNT_ID>_default_hotbar-updates`. Cloudflare describes it as read, write and list objects in that bucket, which covers the workflow's head, put, copy, list and delete calls. It can't touch other buckets, bucket settings, the Worker or DNS.

Store three secrets in the `release` environment:

- `R2_ACCESS_KEY_ID`: the token's Access Key ID.
- `R2_SECRET_ACCESS_KEY`: its Secret Access Key.
- `R2_ENDPOINT`: `https://<ACCOUNT_ID>.r2.cloudflarestorage.com`.

The Worker needs none of them.
