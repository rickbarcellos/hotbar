import { vi } from 'vitest';

export type Contact = { unsubscribed: boolean; segments: Set<string> };
export type SentEmail = { from: string; to: string[]; subject: string; text: string; html?: string; reply_to?: string };

const reply = (status: number, body: unknown = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

export function fakeResend(apiKey = 're_test') {
  const state = {
    contacts: new Map<string, Contact>(),
    sent: [] as SentEmail[],
    requests: 0,
    outage: 0,
  };
  const keys = new Map<string, { body: string; id: string }>();

  function handle(method: string, path: string, headers: Headers, raw: string): Response {
    if (state.outage) return reply(state.outage);
    if (headers.get('authorization') !== `Bearer ${apiKey}`) return reply(401);
    const body = raw ? JSON.parse(raw) : undefined;
    const [, resource, rawEmail, sub, segment] = path.split('/');
    const email = rawEmail ? decodeURIComponent(rawEmail).toLowerCase() : '';
    const found = state.contacts.get(email);

    if (method === 'POST' && path === '/emails') {
      const key = headers.get('idempotency-key');
      const prior = key ? keys.get(key) : undefined;
      if (prior) return prior.body === raw ? reply(200, { id: prior.id }) : reply(409, { name: 'invalid_idempotent_request' });
      state.sent.push(body);
      const id = `email_${state.sent.length}`;
      if (key) keys.set(key, { body: raw, id });
      return reply(200, { id });
    }
    if (method === 'POST' && path === '/contacts') {
      const address = String(body.email).toLowerCase();
      if (state.contacts.has(address)) return reply(409, { message: 'Contact already exists' });
      state.contacts.set(address, { unsubscribed: Boolean(body.unsubscribed), segments: new Set((body.segments ?? []).map((s: { id: string }) => s.id)) });
      return reply(201, { id: address });
    }
    if (resource === 'contacts' && method === 'PATCH' && !sub) {
      if (!found) return reply(404, { message: 'Contact not found' });
      if (typeof body.unsubscribed === 'boolean') found.unsubscribed = body.unsubscribed;
      return reply(200, { id: email });
    }
    if (resource === 'contacts' && method === 'POST' && sub === 'segments' && segment) {
      if (!found) return reply(404, { message: 'Contact not found' });
      if (found.segments.has(segment)) return reply(409, { message: 'Contact already in segment' });
      found.segments.add(segment);
      return reply(200, { id: segment });
    }
    throw new Error(`Unexpected Resend call: ${method} ${path}`);
  }

  vi.stubGlobal(
    'fetch',
    vi.fn(async (input: string | URL | Request, init: RequestInit = {}) => {
      const url = new URL(String(input));
      if (url.origin !== 'https://api.resend.com') throw new Error(`Unexpected fetch: ${url}`);
      state.requests += 1;
      return handle(init.method ?? 'GET', url.pathname, new Headers(init.headers), typeof init.body === 'string' ? init.body : '');
    }),
  );
  return state;
}
