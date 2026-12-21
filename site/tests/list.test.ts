import { afterEach, describe, expect, it, vi } from 'vitest';
import { createContext } from 'astro/middleware';
import { ALL as confirm } from '../src/pages/api/confirm';
import { unsubscribeHandler } from '../src/lib/subscribe';
import { RateLimiter } from '../src/lib/http';
import { signToken } from '../src/lib/token';
import { fakeResend } from './fake-resend';
import { post } from './mock-fetch';

const env = { RESEND_API_KEY: 're_test', CONFIRM_SECRET: 'test-secret' };
const issuedAt = Math.floor(Date.now() / 1000);
const confirmUrl = 'https://gethotbar.app/api/confirm';
const unsubscribeUrl = 'https://gethotbar.app/api/unsubscribe';
const confirmToken = (email = 'ada@example.com', secret = env.CONFIRM_SECRET) => signToken(secret, { purpose: 'confirm', email, issuedAt });
const unsubscribeToken = (email = 'ada@example.com', secret = env.CONFIRM_SECRET) => signToken(secret, { purpose: 'unsubscribe', email });
const unsubscribe = (token: string, e: Record<string, string> = env) =>
  unsubscribeHandler(new RateLimiter(100, 600_000))(post(unsubscribeUrl, { token }), e, '1.1.1.1');
const quiet = () => vi.spyOn(console, 'error').mockImplementation(() => {});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('POST /api/confirm', () => {
  it('retires even fresh, valid confirmations without sending a receipt or resubscribing anyone', async () => {
    const resend = fakeResend();
    const contact = { unsubscribed: true, segments: new Set(['seg_launch']) };
    resend.contacts.set('ada@example.com', contact);
    const token = await confirmToken();
    for (const body of [
      { token }, { token }, { token: await confirmToken('new@example.com') },
      { token: await signToken(env.CONFIRM_SECRET, { purpose: 'confirm', email: 'ada@example.com', issuedAt: 0 }) },
      { token: await confirmToken('ada@example.com', 'other-secret') }, { token: await unsubscribeToken() },
      {}, { token: '' }, { token: 7 }, { token: 'a'.repeat(513) },
    ]) {
      const res = await confirm(createContext({ request: post(confirmUrl, body), defaultLocale: 'en' }));
      expect(res.status).toBe(410);
      expect(res.headers.get('cache-control')).toBe('no-store');
    }
    expect(resend.requests).toBe(0);
    expect(resend.sent).toHaveLength(0);
    expect(resend.contacts).toEqual(new Map([['ada@example.com', { unsubscribed: true, segments: new Set(['seg_launch']) }]]));
  });

  it('answers GET with 405 and touches nothing, even with a valid token in the URL', async () => {
    const resend = fakeResend();
    for (const url of [confirmUrl, `${confirmUrl}?token=${encodeURIComponent(await confirmToken())}`]) {
      const res = await confirm(createContext({ request: new Request(url), defaultLocale: 'en' }));
      expect(res.status).toBe(405);
      expect(res.headers.get('allow')).toBe('POST');
    }
    expect(resend.requests).toBe(0);
  });
});

describe('POST /api/unsubscribe', () => {
  it('marks a confirmed contact unsubscribed', async () => {
    const resend = fakeResend();
    resend.contacts.set('ada@example.com', { unsubscribed: false, segments: new Set(['seg_launch']) });
    const res = await unsubscribe(await unsubscribeToken());
    expect(res.status).toBe(200);
    expect(resend.contacts.get('ada@example.com')).toEqual({ unsubscribed: true, segments: new Set(['seg_launch']) });
  });

  it('answers 200 for an address that never joined and stores nothing', async () => {
    const resend = fakeResend();
    expect((await unsubscribe(await unsubscribeToken('new@example.com'))).status).toBe(200);
    expect(resend.contacts.size).toBe(0);
  });

  it('answers 400 for a forged token or a confirm token and touches nothing', async () => {
    const resend = fakeResend();
    for (const token of [await unsubscribeToken('ada@example.com', 'other-secret'), await confirmToken()]) {
      expect((await unsubscribe(token)).status).toBe(400);
    }
    expect(resend.requests).toBe(0);
  });

  it('answers GET with 405 and touches nothing, even with a valid token in the URL', async () => {
    const resend = fakeResend();
    for (const url of [unsubscribeUrl, `${unsubscribeUrl}?token=${encodeURIComponent(await unsubscribeToken())}`]) {
      const res = await unsubscribeHandler(new RateLimiter(100, 600_000))(new Request(url), env, '1.1.1.1');
      expect(res.status).toBe(405);
    }
    expect(resend.requests).toBe(0);
  });

  it.each(['RESEND_API_KEY', 'CONFIRM_SECRET'])('answers 503 without %s', async (name) => {
    quiet();
    const resend = fakeResend();
    const { [name]: _, ...partial } = env as Record<string, string>;
    expect((await unsubscribe(await unsubscribeToken(), partial)).status).toBe(503);
    expect(resend.requests).toBe(0);
  });
});
