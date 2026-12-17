const IMMUTABLE = "public, max-age=31536000, immutable";
const DISK_IMAGE = "application/x-apple-diskimage";

const ROUTES = [
  { path: /^\/appcast\.xml$/, type: "application/xml; charset=utf-8", cache: "no-cache" },
  { path: /^\/Hotbar-[1-9][0-9]{1,3}\.zip$/, type: "application/zip", cache: IMMUTABLE },
  { path: /^\/Hotbar\.dmg$/, type: DISK_IMAGE, cache: "no-cache" },
  { path: /^\/Hotbar-[1-9][0-9]{0,2}\.[0-9]{1,3}(\.[0-9]{1,3})?\.dmg$/, type: DISK_IMAGE, cache: IMMUTABLE },
];

const REASONS = {
  404: "Not Found",
  405: "Method Not Allowed",
  412: "Precondition Failed",
  416: "Range Not Satisfiable",
  503: "Service Unavailable",
};

export default {
  async fetch(request, env) {
    try {
      return await serve(request, env.UPDATES);
    } catch {
      return refuse(503, { "Retry-After": "60" });
    }
  },
};

export async function serve(request, bucket) {
  const { pathname } = new URL(request.url);
  const route = ROUTES.find(({ path }) => path.test(pathname));
  if (route === undefined) return refuse(404);
  if (request.method !== "GET" && request.method !== "HEAD") return refuse(405, { Allow: "GET, HEAD" });

  const key = pathname.slice(1);
  const range = request.method === "GET" ? request.headers.get("Range") : null;
  const object = request.method === "GET" && range === null ? await bucket.get(key) : await bucket.head(key);
  if (object === null) return refuse(404);

  const validators = {
    "Cache-Control": route.cache,
    ETag: object.httpEtag,
    "Last-Modified": object.uploaded.toUTCString(),
  };
  const blocked = precondition(request.headers, object);
  if (blocked !== 0) {
    await object.body?.cancel();
    return blocked === 304 ? new Response(null, { status: 304, headers: validators }) : refuse(412);
  }

  const headers = new Headers({
    ...validators,
    "Accept-Ranges": "bytes",
    "Content-Type": route.type,
    "X-Content-Type-Options": "nosniff",
  });
  if (range === null) {
    headers.set("Content-Length", String(object.size));
    return new Response(object.body ?? null, { status: 200, headers });
  }

  const span = rangeApplies(request.headers, object) ? byteRange(range, object.size) : undefined;
  if (span === null) return refuse(416, { "Content-Range": `bytes */${object.size}` });
  const part = await bucket.get(key, { onlyIf: { etagMatches: object.etag }, ...(span && { range: span }) });
  if (part === null || !("body" in part)) return refuse(503, { "Retry-After": "1" });
  if (span === undefined) {
    headers.set("Content-Length", String(object.size));
    return new Response(part.body, { status: 200, headers });
  }
  headers.set("Content-Length", String(span.length));
  headers.set("Content-Range", `bytes ${span.offset}-${span.offset + span.length - 1}/${object.size}`);
  return new Response(part.body, { status: 206, headers });
}

function refuse(status, extra = {}) {
  return new Response(`${status} ${REASONS[status]}\n`, {
    status,
    headers: {
      "Cache-Control": "no-store",
      "Content-Type": "text/plain; charset=utf-8",
      "X-Content-Type-Options": "nosniff",
      ...extra,
    },
  });
}

function precondition(headers, object) {
  const modified = seconds(object.uploaded.getTime());
  const ifMatch = headers.get("If-Match");
  if (ifMatch !== null) {
    if (!matches(ifMatch, object.httpEtag, false)) return 412;
  } else {
    const since = httpDate(headers.get("If-Unmodified-Since"));
    if (since !== null && modified > since) return 412;
  }
  const ifNoneMatch = headers.get("If-None-Match");
  if (ifNoneMatch !== null) {
    if (matches(ifNoneMatch, object.httpEtag, true)) return 304;
  } else {
    const since = httpDate(headers.get("If-Modified-Since"));
    if (since !== null && modified <= since) return 304;
  }
  return 0;
}

function matches(field, etag, weak) {
  if (field.trim() === "*") return true;
  for (const [, prefix, tag] of field.matchAll(/(W\/)?("[^"]*")/g)) {
    if (tag === etag && (weak || prefix === undefined)) return true;
  }
  return false;
}

function rangeApplies(headers, object) {
  const field = headers.get("If-Range");
  return field === null || field.trim() === object.httpEtag;
}

function byteRange(field, size) {
  const spec = /^bytes=([0-9]*)-([0-9]*)$/i.exec(field.trim());
  if (spec === null || (spec[1] === "" && spec[2] === "")) return undefined;
  if (spec[1] === "") {
    const length = Math.min(Number(spec[2]), size);
    return length === 0 ? null : { offset: size - length, length };
  }
  const first = Number(spec[1]);
  const last = spec[2] === "" ? Infinity : Number(spec[2]);
  if (last < first) return undefined;
  if (first >= size) return null;
  return { offset: first, length: Math.min(last, size - 1) - first + 1 };
}

function httpDate(value) {
  if (value === null) return null;
  const time = Date.parse(value);
  return Number.isNaN(time) ? null : seconds(time);
}

function seconds(milliseconds) {
  return Math.floor(milliseconds / 1000);
}
