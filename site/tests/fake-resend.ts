import { vi } from 'vitest';

export type Contact = { unsubscribed: boolean; segments: Set<string> };
export type SentEmail = { from: string; to: string[]; subject: string; text: string; html?: string; reply_to?: string; scheduled_at?: string };
export type Scheduled = { email: SentEmail; status: 'scheduled' | 'canceled' | 'sent' };

const reply = (status: number, body: unknown = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

export function fakeResend(apiKey = 're_test') {
  const state = {
    contacts: new Map<string, Contact>(),
    sent: [] as SentEmail[],
    scheduled: new Map<string, Scheduled>(),
    requests: 0,
    cancels: 0,
    outage: 0,
    fail: undefined as ((method: string, path: string, body: any) => number | undefined) | undefined,
  };
  const keys = new Map<string, { body: string; id: string }>();
  let ids = 0;

  function handle(method: string, path: string, headers: Headers, raw: string): Response {
    if (state.outage) return reply(state.outage);
    if (headers.get('authorization') !== `Bearer ${apiKey}`) return reply(401);
    const body = raw ? JSON.parse(raw) : undefined;
    if (method === 'POST' && path.endsWith('/cancel')) state.cancels += 1;
    const failure = state.fail?.(method, path, body);
    if (failure) return reply(failure);
    const [, resource, item, sub, segment] = path.split('/');
    const email = resource === 'contacts' && item ? decodeURIComponent(item).toLowerCase() : '';
    const found = state.contacts.get(email);
    const scheduled = resource === 'emails' && item ? state.scheduled.get(decodeURIComponent(item)) : undefined;

    if (method === 'POST' && path === '/emails') {
      const key = headers.get('idempotency-key');
      const prior = key ? keys.get(key) : undefined;
      if (prior) return prior.body === raw ? reply(200, { id: prior.id }) : reply(409, { name: 'invalid_idempotent_request' });
      const id = `email_${++ids}`;
      if (body.scheduled_at) state.scheduled.set(id, { email: body, status: 'scheduled' });
      else state.sent.push(body);
      if (key) keys.set(key, { body: raw, id });
      return reply(200, { id });
    }
    if (resource === 'emails' && method === 'GET' && !sub) {
      if (!scheduled) return reply(404, { message: 'Email not found' });
      return reply(200, { id: item, last_event: scheduled.status === 'sent' ? 'delivered' : scheduled.status });
    }
    if (resource === 'emails' && method === 'POST' && sub === 'cancel') {
      if (scheduled?.status !== 'scheduled') return reply(422, { message: 'Email cannot be canceled' });
      scheduled.status = 'canceled';
      return reply(200, { id: item });
    }
    if (resource === 'contacts' && method === 'GET' && !sub) {
      return found ? reply(200, { id: email, email, unsubscribed: found.unsubscribed }) : reply(404, { message: 'Contact not found' });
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
