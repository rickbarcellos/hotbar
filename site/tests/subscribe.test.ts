import { afterEach, describe, expect, it, vi } from 'vitest';
import { subscribeHandler } from '../src/lib/subscribe';
import { RateLimiter } from '../src/lib/http';
import { mockFetch, post, reply } from './mock-fetch';

const env = { RESEND_API_KEY: 're_test', RESEND_SEGMENT_ID: 'seg_launch' };
const url = 'https://gethotbar.app/api/subscribe';
const handler = () => subscribeHandler(new RateLimiter(10, 600_000));

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('POST /api/subscribe', () => {
  it('adds the address to the launch list segment', async () => {
    const calls = mockFetch((c) => (c.url === 'https://api.resend.com/contacts' ? reply(201, { id: 'contact_1' }) : undefined));
    const res = await handler()(post(url, { email: ' ada@example.com ', intent: 'launch' }), env, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
    expect(calls).toHaveLength(1);
    expect(calls[0].headers.authorization).toBe('Bearer re_test');
    expect(calls[0].body).toEqual({ email: 'ada@example.com', unsubscribed: false, segments: [{ id: 'seg_launch' }] });
  });

  it('adds an existing contact to the segment instead of failing', async () => {
    const calls = mockFetch(
      (c) => (c.url === 'https://api.resend.com/contacts' ? reply(409, { message: 'Contact already exists' }) : undefined),
      (c) => (c.url === 'https://api.resend.com/contacts/ada%40example.com/segments/seg_launch' ? reply(200, { id: 'seg_launch' }) : undefined),
    );
    const res = await handler()(post(url, { email: 'ada@example.com' }), env, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(calls).toHaveLength(2);
  });

  it('accepts a form post without JavaScript', async () => {
    mockFetch((c) => (c.url === 'https://api.resend.com/contacts' ? reply(201) : undefined));
    const req = new Request(url, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: 'intent=launch&email=ada%40example.com',
    });
    expect((await handler()(req, env, '1.1.1.1')).status).toBe(200);
  });

  it('emails the download link once, without a list, for the launch-state mobile form', async () => {
    const calls = mockFetch((c) => (c.url === 'https://api.resend.com/emails' ? reply(200, { id: 'email_1' }) : undefined));
    const res = await handler()(post(url, { email: 'ada@example.com', intent: 'link' }), { RESEND_API_KEY: 're_test' }, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(calls).toHaveLength(1);
    expect(calls[0].body.to).toEqual(['ada@example.com']);
    expect(calls[0].body.subject).toBe('Your Hotbar download link');
    for (const part of [calls[0].body.html, calls[0].body.text]) {
      expect(part).toContain('brew install --cask rickbarcellos/tap/hotbar');
      expect(part).not.toContain('Unsubscribe');
    }
  });

  it('returns 502 when Resend fails', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    mockFetch((c) => (c.url === 'https://api.resend.com/contacts' ? reply(500) : undefined));
    const res = await handler()(post(url, { email: 'ada@example.com' }), env, '1.1.1.1');
    expect(res.status).toBe(502);
  });

  it.each([
    ['a bad address', { email: 'ada' }],
    ['a missing address', {}],
    ['an unknown intent', { email: 'ada@example.com', intent: 'spam' }],
  ])('rejects %s with 400 and calls nothing', async (_, body) => {
    const calls = mockFetch();
    const res = await handler()(post(url, body), env, '1.1.1.1');
    expect(res.status).toBe(400);
    expect(calls).toHaveLength(0);
  });

  it('returns 503 when Resend is not configured', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const calls = mockFetch();
    const res = await handler()(post(url, { email: 'ada@example.com' }), { RESEND_API_KEY: 're_test' }, '1.1.1.1');
    expect(res.status).toBe(503);
    expect(calls).toHaveLength(0);
  });

  it('rate-limits per IP', async () => {
    mockFetch(() => reply(201));
    const handle = subscribeHandler(new RateLimiter(1, 600_000));
    expect((await handle(post(url, { email: 'ada@example.com' }), env, '9.9.9.9')).status).toBe(200);
    expect((await handle(post(url, { email: 'ada@example.com' }), env, '9.9.9.9')).status).toBe(429);
  });
});
