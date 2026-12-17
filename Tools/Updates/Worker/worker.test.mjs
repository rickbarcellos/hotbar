import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import worker from "./worker.js";

const metadata = JSON.parse(readFileSync(new URL("./metadata.json", import.meta.url)));

const ORIGIN = "https://updates.gethotbar.app";
const UPLOADED = new Date("2026-12-17T12:00:00.250Z");

function bytes(length, seed) {
  return Uint8Array.from({ length }, (_, index) => (index * 31 + seed) % 256);
}

class Bucket {
  constructor(entries) {
    this.objects = new Map();
    this.calls = [];
    let tag = 0;
    for (const [key, body] of Object.entries(entries)) {
      tag += 1;
      this.put(key, body, `${tag}`.padStart(32, "0"));
    }
  }

  put(key, body, etag) {
    this.objects.set(key, { key, body, etag, httpEtag: `"${etag}"`, size: body.length, uploaded: UPLOADED });
  }

  metadata(stored) {
    const { body, ...object } = stored;
    return object;
  }

  async head(key) {
    this.calls.push(["head", key]);
    const stored = this.objects.get(key);
    return stored === undefined ? null : this.metadata(stored);
  }

  async get(key, options = {}) {
    this.calls.push(["get", key, options]);
    const stored = this.objects.get(key);
    if (stored === undefined) return null;
    const object = this.metadata(stored);
    if (options.onlyIf !== undefined && options.onlyIf.etagMatches !== stored.etag) return object;
    const { offset = 0, length = stored.size - offset } = options.range ?? {};
    return { ...object, body: new Blob([stored.body.slice(offset, offset + length)]).stream() };
  }
}

const zip = bytes(1000, 7);
const files = {
  "appcast.xml": new TextEncoder().encode('<?xml version="1.0" encoding="utf-8"?><rss/>'),
  "Hotbar-21.zip": zip,
  "Hotbar.dmg": bytes(700, 3),
  "Hotbar-1.0.dmg": bytes(700, 3),
  "Hotbar-1.0.1.dmg": bytes(600, 5),
  "appcasts/appcast-21.xml": new TextEncoder().encode("<rss/>"),
};

async function fetch(path, init = {}, bucket = new Bucket(files)) {
  const env = { [metadata.bindings[0].name]: bucket };
  const response = await worker.fetch(new Request(ORIGIN + path, init), env);
  assert.equal(response.headers.get("Location"), null);
  assert.equal(response.headers.get("Set-Cookie"), null);
  assert.ok(bucket.calls.length <= 2, `${bucket.calls.length} bucket operations`);
  const body = new Uint8Array(await response.arrayBuffer());
  return { response, body, bucket, headers: Object.fromEntries(response.headers) };
}

const etag = (bucket, key) => bucket.objects.get(key).httpEtag;

test("deploys as one module bound only to the private bucket, with logs, traces, Logpush and tails off", () => {
  assert.deepEqual(metadata, {
    main_module: "worker.js",
    compatibility_date: metadata.compatibility_date,
    bindings: [{ type: "r2_bucket", name: "UPDATES", bucket_name: "hotbar-updates" }],
    observability: { enabled: false, logs: { enabled: false, invocation_logs: false }, traces: { enabled: false } },
    logpush: false,
    tail_consumers: [],
  });
  assert.match(metadata.compatibility_date, /^20[0-9]{2}-[0-9]{2}-[0-9]{2}$/);
});

test("serves each public file with a direct 200 and its own type and cache policy", async () => {
  const expected = [
    ["/appcast.xml", "application/xml; charset=utf-8", "no-cache"],
    ["/Hotbar-21.zip", "application/zip", "public, max-age=31536000, immutable"],
    ["/Hotbar.dmg", "application/x-apple-diskimage", "no-cache"],
    ["/Hotbar-1.0.dmg", "application/x-apple-diskimage", "public, max-age=31536000, immutable"],
    ["/Hotbar-1.0.1.dmg", "application/x-apple-diskimage", "public, max-age=31536000, immutable"],
  ];
  for (const [path, type, cache] of expected) {
    const { response, body, bucket, headers } = await fetch(path);
    const key = path.slice(1);
    assert.equal(response.status, 200, path);
    assert.deepEqual(body, files[key], path);
    assert.deepEqual(headers, {
      "accept-ranges": "bytes",
      "cache-control": cache,
      "content-length": String(files[key].length),
      "content-type": type,
      etag: etag(bucket, key),
      "last-modified": "Thu, 17 Dec 2026 12:00:00 GMT",
      "x-content-type-options": "nosniff",
    }, path);
    assert.deepEqual(bucket.calls, [["get", key, {}]], path);
  }
});

test("ignores the query string", async () => {
  const { response, body } = await fetch("/Hotbar-21.zip?source=site");
  assert.equal(response.status, 200);
  assert.deepEqual(body, zip);
});

test("answers HEAD with the full length and no body from object metadata alone", async () => {
  const { response, body, bucket, headers } = await fetch("/Hotbar-21.zip", { method: "HEAD" });
  assert.equal(response.status, 200);
  assert.equal(body.length, 0);
  assert.equal(headers["content-length"], "1000");
  assert.equal(headers["content-type"], "application/zip");
  assert.deepEqual(bucket.calls, [["head", "Hotbar-21.zip"]]);
});

test("answers 404 without touching storage for anything outside the four routes", async () => {
  const paths = [
    "/", "/index.html", "/appcasts/appcast-21.xml", "/appcast.xml.sig", "/Appcast.xml", "/hotbar.dmg",
    "/Hotbar-21.ZIP", "/Hotbar-021.zip", "/Hotbar-5.zip", "/Hotbar-12345.zip", "/Hotbar-1.zip", "/Hotbar-1.0.zip",
    "/Hotbar-01.0.dmg", "/Hotbar-1.0.dmg/", "/Hotbar-21.zip/x", "/x/Hotbar-21.zip", "/%61ppcast.xml",
    "/Hotbar%2D21.zip", "/robots.txt", "/favicon.ico", "/.well-known/security.txt",
  ];
  for (const path of paths) {
    const { response, bucket, headers, body } = await fetch(path);
    assert.equal(response.status, 404, path);
    assert.equal(headers["cache-control"], "no-store", path);
    assert.equal(new TextDecoder().decode(body), "404 Not Found\n", path);
    assert.deepEqual(bucket.calls, [], path);
  }
});

test("answers 404 for a route whose object is not in the bucket", async () => {
  const { response, headers } = await fetch("/Hotbar-22.zip");
  assert.equal(response.status, 404);
  assert.equal(headers["cache-control"], "no-store");
  const { response: ranged } = await fetch("/Hotbar-22.zip", { headers: { Range: "bytes=0-1" } });
  assert.equal(ranged.status, 404);
});

test("allows only GET and HEAD", async () => {
  for (const method of ["POST", "PUT", "DELETE", "PATCH", "OPTIONS"]) {
    const { response, bucket, headers } = await fetch("/Hotbar-21.zip", { method });
    assert.equal(response.status, 405, method);
    assert.equal(headers.allow, "GET, HEAD", method);
    assert.deepEqual(bucket.calls, [], method);
    const { response: unknown } = await fetch("/upload", { method });
    assert.equal(unknown.status, 404, method);
  }
});

test("serves single byte ranges as 206 with an exact Content-Range", async () => {
  const cases = [
    ["bytes=0-9", 0, 10],
    ["bytes=990-", 990, 10],
    ["bytes=-4", 996, 4],
    ["bytes=-5000", 0, 1000],
    ["bytes=0-", 0, 1000],
    ["bytes=500-500", 500, 1],
    ["bytes=900-99999999999999999999", 900, 100],
    ["BYTES=1-2", 1, 2],
  ];
  for (const [range, offset, length] of cases) {
    const { response, body, bucket, headers } = await fetch("/Hotbar-21.zip", { headers: { Range: range } });
    assert.equal(response.status, 206, range);
    assert.deepEqual(body, zip.slice(offset, offset + length), range);
    assert.equal(headers["content-range"], `bytes ${offset}-${offset + length - 1}/1000`, range);
    assert.equal(headers["content-length"], String(length), range);
    assert.equal(headers["content-type"], "application/zip", range);
    assert.deepEqual(bucket.calls, [
      ["head", "Hotbar-21.zip"],
      ["get", "Hotbar-21.zip", { onlyIf: { etagMatches: bucket.objects.get("Hotbar-21.zip").etag }, range: { offset, length } }],
    ], range);
  }
});

test("answers 416 with the current length when no requested byte exists", async () => {
  for (const range of ["bytes=1000-", "bytes=1000-1001", "bytes=5000-6000", "bytes=-0"]) {
    const { response, bucket, headers } = await fetch("/Hotbar-21.zip", { headers: { Range: range } });
    assert.equal(response.status, 416, range);
    assert.equal(headers["content-range"], "bytes */1000", range);
    assert.equal(headers["cache-control"], "no-store", range);
    assert.deepEqual(bucket.calls, [["head", "Hotbar-21.zip"]], range);
  }
});

test("ignores Range headers it does not serve and sends the whole file", async () => {
  for (const range of ["bytes=9-3", "bytes=0-1,4-5", "items=0-1", "bytes=-", "bytes=a-b", "bytes 0-1"]) {
    const { response, body, headers } = await fetch("/Hotbar-21.zip", { headers: { Range: range } });
    assert.equal(response.status, 200, range);
    assert.deepEqual(body, zip, range);
    assert.equal(headers["content-length"], "1000", range);
    assert.equal(headers["content-range"], undefined, range);
  }
});

test("ignores Range on HEAD", async () => {
  const { response, headers } = await fetch("/Hotbar-21.zip", { method: "HEAD", headers: { Range: "bytes=0-9" } });
  assert.equal(response.status, 200);
  assert.equal(headers["content-length"], "1000");
});

test("resumes only when If-Range names the current strong ETag", async () => {
  const bucket = new Bucket(files);
  const current = etag(bucket, "Hotbar.dmg");
  const resumed = await fetch("/Hotbar.dmg", { headers: { Range: "bytes=100-", "If-Range": current } }, bucket);
  assert.equal(resumed.response.status, 206);
  assert.deepEqual(resumed.body, files["Hotbar.dmg"].slice(100));
  for (const validator of ['"0000"', `W/${current}`, "Thu, 17 Dec 2026 12:00:00 GMT"]) {
    const { response, body } = await fetch("/Hotbar.dmg", { headers: { Range: "bytes=100-", "If-Range": validator } });
    assert.equal(response.status, 200, validator);
    assert.deepEqual(body, files["Hotbar.dmg"], validator);
  }
});

test("revalidates with If-None-Match and If-Modified-Since", async () => {
  const bucket = new Bucket(files);
  const current = etag(bucket, "appcast.xml");
  const notModified = [
    { "If-None-Match": current },
    { "If-None-Match": `W/${current}` },
    { "If-None-Match": `"other", ${current}` },
    { "If-None-Match": "*" },
    { "If-Modified-Since": "Thu, 17 Dec 2026 12:00:00 GMT" },
    { "If-Modified-Since": "Fri, 18 Dec 2026 00:00:00 GMT" },
    { "If-None-Match": current, Range: "bytes=0-1" },
  ];
  for (const conditions of notModified) {
    for (const method of ["GET", "HEAD"]) {
      const { response, body, headers } = await fetch("/appcast.xml", { method, headers: conditions });
      assert.equal(response.status, 304, JSON.stringify(conditions));
      assert.equal(body.length, 0);
      assert.deepEqual(headers, {
        "cache-control": "no-cache",
        etag: current,
        "last-modified": "Thu, 17 Dec 2026 12:00:00 GMT",
      });
    }
  }
  const modified = [
    { "If-None-Match": '"other"' },
    { "If-Modified-Since": "Thu, 17 Dec 2026 11:59:59 GMT" },
    { "If-Modified-Since": "not a date" },
    { "If-None-Match": '"other"', "If-Modified-Since": "Fri, 18 Dec 2026 00:00:00 GMT" },
  ];
  for (const conditions of modified) {
    const { response, body } = await fetch("/appcast.xml", { headers: conditions });
    assert.equal(response.status, 200, JSON.stringify(conditions));
    assert.deepEqual(body, files["appcast.xml"]);
  }
});

test("refuses with 412 when If-Match or If-Unmodified-Since fails", async () => {
  const bucket = new Bucket(files);
  const current = etag(bucket, "Hotbar-21.zip");
  for (const conditions of [
    { "If-Match": '"other"' },
    { "If-Match": `W/${current}` },
    { "If-Unmodified-Since": "Thu, 17 Dec 2026 11:59:59 GMT" },
  ]) {
    const { response, headers } = await fetch("/Hotbar-21.zip", { headers: conditions });
    assert.equal(response.status, 412, JSON.stringify(conditions));
    assert.equal(headers["cache-control"], "no-store");
  }
  for (const conditions of [{ "If-Match": current }, { "If-Match": "*" }, { "If-Unmodified-Since": "Thu, 17 Dec 2026 12:00:00 GMT" }]) {
    const { response } = await fetch("/Hotbar-21.zip", { headers: conditions });
    assert.equal(response.status, 200, JSON.stringify(conditions));
  }
});

test("never mixes two files when the object changes during a ranged read", async () => {
  const bucket = new Bucket(files);
  const head = bucket.head.bind(bucket);
  bucket.head = async (key) => {
    const object = await head(key);
    bucket.put(key, bytes(800, 9), "f".repeat(32));
    return object;
  };
  const { response, headers } = await fetch("/Hotbar.dmg", { headers: { Range: "bytes=0-9" } }, bucket);
  assert.equal(response.status, 503);
  assert.equal(headers["retry-after"], "1");
  assert.equal(headers["cache-control"], "no-store");
});

test("answers 503 without detail when storage fails", async () => {
  const bucket = new Bucket(files);
  bucket.get = async () => {
    throw new Error("storage unavailable");
  };
  const { response, body, headers } = await fetch("/appcast.xml", {}, bucket);
  assert.equal(response.status, 503);
  assert.equal(new TextDecoder().decode(body), "503 Service Unavailable\n");
  assert.equal(headers["cache-control"], "no-store");
  assert.equal(headers["retry-after"], "60");
});
