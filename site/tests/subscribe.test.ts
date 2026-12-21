import { afterEach, describe, expect, it, vi } from 'vitest';
import { subscribeHandler } from '../src/lib/subscribe';
import { RateLimiter } from '../src/lib/http';
import { fakeResend } from './fake-resend';
import { post } from './mock-fetch';

const env = { RESEND_API_KEY: 're_test', HOTBAR_LAUNCHED: '1' };
const link = { email: 'ada@example.com', intent: 'link' };
const url = 'https://gethotbar.app/api/subscribe';

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('POST /api/subscribe', () => {
  it.each(['', '1'])('rejects old launch forms, even with no intent (HOTBAR_LAUNCHED=%j)', async (launched) => {
    const resend = fakeResend();
    const handle = subscribeHandler();
    const settings = { ...env, HOTBAR_LAUNCHED: launched, RESEND_SEGMENT_ID: 'seg_launch', CONFIRM_SECRET: 'test-secret' };
    for (const intent of ['launch', undefined]) {
      const form = new URLSearchParams({ email: 'ada@example.com' });
      if (intent) form.set('intent', intent);
      for (const request of [post(url, { email: 'ada@example.com', intent }), new Request(url, { method: 'POST', body: form })]) {
        expect((await handle(request, settings, '1.1.1.1')).status).toBe(410);
      }
    }
    expect(resend.requests).toBe(0);
  });

  it('refuses download mail on a preview even with a key and the launch flag', async () => {
    const resend = fakeResend();
    const settings = { ...env, VERCEL_ENV: 'preview' };
    const res = await subscribeHandler()(post(url, link), settings, '1.1.1.1');
    expect(res.status).toBe(503);
    expect(resend.requests).toBe(0);
  });

  it('accepts a form post without JavaScript', async () => {
    const resend = fakeResend();
    const req = new Request(url, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: 'intent=link&email=ada%40example.com',
    });
    expect((await subscribeHandler()(req, env, '1.1.1.1')).status).toBe(200);
    expect(resend.sent.map((e) => e.subject)).toEqual(['Your Hotbar download link']);
  });

  it('emails the download link once, without a list, for the launch-state mobile form', async () => {
    const resend = fakeResend();
    const res = await subscribeHandler()(post(url, link), env, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(resend.contacts.size).toBe(0);
    expect(resend.sent).toHaveLength(1);
    const [email] = resend.sent;
    expect(email.to).toEqual(['ada@example.com']);
    expect(email.subject).toBe('Your Hotbar download link');
    for (const part of [email.html, email.text]) {
      expect(part).toContain('https://updates.gethotbar.app/Hotbar.dmg');
      expect(part).not.toContain('Unsubscribe');
    }
  });

  it('refuses the download link before launch and sends nothing', async () => {
    const resend = fakeResend();
    const res = await subscribeHandler()(post(url, link), { RESEND_API_KEY: 're_test' }, '1.1.1.1');
    expect(res.status).toBe(400);
    expect(resend.requests).toBe(0);
  });

  it('returns 502 when Resend fails', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    fakeResend().outage = 500;
    const res = await subscribeHandler()(post(url, link), env, '1.1.1.1');
    expect(res.status).toBe(502);
  });

  it.each([
    ['a bad address', { email: 'ada', intent: 'link' }],
    ['a missing address', { intent: 'link' }],
    ['malformed JSON', '{'],
    ['a null intent', { email: 'ada@example.com', intent: null }],
    ['an unknown intent', { email: 'ada@example.com', intent: 'spam' }],
  ])('rejects %s with 400 and calls nothing', async (_, body) => {
    const resend = fakeResend();
    const res = await subscribeHandler()(post(url, body), env, '1.1.1.1');
    expect(res.status).toBe(400);
    expect(resend.requests).toBe(0);
  });

  it('returns 503 for the download link without RESEND_API_KEY', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const resend = fakeResend();
    const res = await subscribeHandler()(post(url, link), { HOTBAR_LAUNCHED: '1' }, '1.1.1.1');
    expect(res.status).toBe(503);
    expect(resend.requests).toBe(0);
  });

  it('rate-limits per IP', async () => {
    const resend = fakeResend();
    const handle = subscribeHandler(new RateLimiter(1, 600_000));
    expect((await handle(post(url, link), env, '9.9.9.9')).status).toBe(200);
    expect((await handle(post(url, link), env, '9.9.9.9')).status).toBe(429);
    expect((await handle(post(url, link), env, '1.1.1.1')).status).toBe(200);
    expect(resend.sent).toHaveLength(2);
  });
});
