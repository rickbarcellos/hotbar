import { afterEach, describe, expect, it, vi } from 'vitest';
import { subscribeHandler } from '../src/lib/subscribe';
import { RateLimiter } from '../src/lib/http';
import { fakeResend } from './fake-resend';
import { post } from './mock-fetch';

const env = { RESEND_API_KEY: 're_test', RESEND_SEGMENT_ID: 'seg_launch' };
const url = 'https://gethotbar.app/api/subscribe';
const handler = () => subscribeHandler(new RateLimiter(10, 600_000));

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('POST /api/subscribe', () => {
  it('adds the address to the launch list segment', async () => {
    const resend = fakeResend();
    const res = await handler()(post(url, { email: ' ada@example.com ', intent: 'launch' }), env, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
    expect(resend.contacts).toEqual(new Map([['ada@example.com', { unsubscribed: false, segments: new Set(['seg_launch']) }]]));
  });

  it('adds an existing contact to the segment instead of failing', async () => {
    const resend = fakeResend();
    resend.contacts.set('ada@example.com', { unsubscribed: true, segments: new Set() });
    const res = await handler()(post(url, { email: 'ada@example.com' }), env, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(resend.contacts.get('ada@example.com')).toEqual({ unsubscribed: false, segments: new Set(['seg_launch']) });
  });

  it('accepts a form post without JavaScript', async () => {
    const resend = fakeResend();
    const req = new Request(url, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: 'intent=launch&email=ada%40example.com',
    });
    expect((await handler()(req, env, '1.1.1.1')).status).toBe(200);
    expect(resend.contacts.has('ada@example.com')).toBe(true);
  });

  it('emails the download link once, without a list, for the launch-state mobile form', async () => {
    const resend = fakeResend();
    const res = await handler()(post(url, { email: 'ada@example.com', intent: 'link' }), { RESEND_API_KEY: 're_test' }, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(resend.contacts.size).toBe(0);
    expect(resend.sent).toHaveLength(1);
    const [email] = resend.sent;
    expect(email.to).toEqual(['ada@example.com']);
    expect(email.subject).toBe('Your Hotbar download link');
    for (const part of [email.html, email.text]) {
      expect(part).toContain('brew install --cask rickbarcellos/tap/hotbar');
      expect(part).not.toContain('Unsubscribe');
    }
  });

  it('returns 502 when Resend fails', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    fakeResend().outage = 500;
    const res = await handler()(post(url, { email: 'ada@example.com' }), env, '1.1.1.1');
    expect(res.status).toBe(502);
  });

  it.each([
    ['a bad address', { email: 'ada' }],
    ['a missing address', {}],
    ['an unknown intent', { email: 'ada@example.com', intent: 'spam' }],
  ])('rejects %s with 400 and calls nothing', async (_, body) => {
    const resend = fakeResend();
    const res = await handler()(post(url, body), env, '1.1.1.1');
    expect(res.status).toBe(400);
    expect(resend.requests).toBe(0);
  });

  it('returns 503 when Resend is not configured', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const resend = fakeResend();
    const res = await handler()(post(url, { email: 'ada@example.com' }), { RESEND_API_KEY: 're_test' }, '1.1.1.1');
    expect(res.status).toBe(503);
    expect(resend.requests).toBe(0);
  });

  it('rate-limits per IP', async () => {
    fakeResend();
    const handle = subscribeHandler(new RateLimiter(1, 600_000));
    expect((await handle(post(url, { email: 'ada@example.com' }), env, '9.9.9.9')).status).toBe(200);
    expect((await handle(post(url, { email: 'ada@example.com' }), env, '9.9.9.9')).status).toBe(429);
  });
});
