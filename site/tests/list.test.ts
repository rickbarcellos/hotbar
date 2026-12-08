import { afterEach, describe, expect, it, vi } from 'vitest';
import { confirmHandler, unsubscribeHandler } from '../src/lib/subscribe';
import { RateLimiter } from '../src/lib/http';
import { signToken } from '../src/lib/token';
import { fakeResend } from './fake-resend';
import { post } from './mock-fetch';

const env = { RESEND_API_KEY: 're_test', RESEND_SEGMENT_ID: 'seg_launch', CONFIRM_SECRET: 'test-secret' };
const issuedAt = 1_765_238_400;
const at = (seconds: number) => () => (issuedAt + seconds) * 1000;
const hour = 3600;
const confirmUrl = 'https://gethotbar.app/api/confirm';
const unsubscribeUrl = 'https://gethotbar.app/api/unsubscribe';
const confirmToken = (email = 'ada@example.com', secret = env.CONFIRM_SECRET) => signToken(secret, { purpose: 'confirm', email, issuedAt });
const unsubscribeToken = (email = 'ada@example.com', secret = env.CONFIRM_SECRET) => signToken(secret, { purpose: 'unsubscribe', email });
const confirm = (token: string, now = at(60), e: Record<string, string> = env) =>
  confirmHandler(new RateLimiter(100, 600_000), now)(post(confirmUrl, { token }), e, '1.1.1.1');
const unsubscribe = (token: string, e: Record<string, string> = env) =>
  unsubscribeHandler(new RateLimiter(100, 600_000))(post(unsubscribeUrl, { token }), e, '1.1.1.1');
const quiet = () => vi.spyOn(console, 'error').mockImplementation(() => {});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('POST /api/confirm', () => {
  it('joins the launch list and sends 02 once', async () => {
    const resend = fakeResend();
    const res = await confirm(await confirmToken());
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
    expect(resend.contacts).toEqual(new Map([['ada@example.com', { unsubscribed: false, segments: new Set(['seg_launch']) }]]));
    expect(resend.sent).toHaveLength(1);
    const [email] = resend.sent;
    const unsubscribeLink = `https://gethotbar.app/unsubscribe#${await unsubscribeToken()}`;
    expect(email).toMatchObject({ from: 'Hotbar <hello@gethotbar.app>', to: ['ada@example.com'], subject: 'You’re on the list' });
    expect(email.html).toContain(`href="${unsubscribeLink}"`);
    expect(email.text).toContain(`Unsubscribe: ${unsubscribeLink}`);
  });

  it('keeps one contact and one 02 across a second click and a refresh', async () => {
    const resend = fakeResend();
    const token = await confirmToken();
    for (const now of [at(60), at(120), at(23 * hour)]) expect((await confirm(token, now)).status).toBe(200);
    expect(resend.contacts.size).toBe(1);
    expect(resend.contacts.get('ada@example.com')?.segments).toEqual(new Set(['seg_launch']));
    expect(resend.sent).toHaveLength(1);
  });

  it('resubscribes an address that unsubscribed before', async () => {
    const resend = fakeResend();
    resend.contacts.set('ada@example.com', { unsubscribed: true, segments: new Set() });
    expect((await confirm(await confirmToken())).status).toBe(200);
    expect(resend.contacts.get('ada@example.com')).toEqual({ unsubscribed: false, segments: new Set(['seg_launch']) });
    expect(resend.sent).toHaveLength(1);
  });

  it('answers 410 for a link older than 24 hours and touches nothing', async () => {
    const resend = fakeResend();
    const res = await confirm(await confirmToken(), at(24 * hour + 1));
    expect(res.status).toBe(410);
    expect(await res.json()).toEqual({ error: 'expired' });
    expect(resend.requests).toBe(0);
  });

  it('answers 400 for forged and tampered tokens and touches nothing', async () => {
    const resend = fakeResend();
    const [email, time, mac] = (await confirmToken()).split('.');
    const [eve] = (await confirmToken('eve@example.com')).split('.');
    for (const token of [
      await confirmToken('ada@example.com', 'other-secret'),
      `${eve}.${time}.${mac}`,
      `${email}.${Number(time) - 1}.${mac}`,
      `${email}.${time}.${mac[0] === 'A' ? 'B' : 'A'}${mac.slice(1)}`,
      await unsubscribeToken(),
    ]) {
      const res = await confirm(token);
      expect(res.status).toBe(400);
      expect(await res.json()).toEqual({ error: 'invalid' });
    }
    expect(resend.requests).toBe(0);
  });

  it.each([{}, { token: '' }, { token: 7 }, { token: 'a'.repeat(513) }])('answers 400 for the body %j', async (body) => {
    const resend = fakeResend();
    const res = await confirmHandler(new RateLimiter(100, 600_000), at(60))(post(confirmUrl, body), env, '1.1.1.1');
    expect(res.status).toBe(400);
    expect(resend.requests).toBe(0);
  });

  it('answers GET with 405 and touches nothing, even with a valid token in the URL', async () => {
    const resend = fakeResend();
    for (const url of [confirmUrl, `${confirmUrl}?token=${encodeURIComponent(await confirmToken())}`]) {
      const res = await confirmHandler(new RateLimiter(100, 600_000), at(60))(new Request(url), env, '1.1.1.1');
      expect(res.status).toBe(405);
      expect(res.headers.get('allow')).toBe('POST');
    }
    expect(resend.requests).toBe(0);
  });

  it.each(['RESEND_API_KEY', 'RESEND_SEGMENT_ID', 'CONFIRM_SECRET'])('answers 503 without %s', async (name) => {
    quiet();
    const resend = fakeResend();
    const { [name]: _, ...partial } = env as Record<string, string>;
    expect((await confirm(await confirmToken(), at(60), partial)).status).toBe(503);
    expect(resend.requests).toBe(0);
  });

  it('answers 502 when Resend fails', async () => {
    quiet();
    const resend = fakeResend();
    resend.outage = 500;
    expect((await confirm(await confirmToken())).status).toBe(502);
    expect(resend.sent).toHaveLength(0);
  });
});

describe('POST /api/unsubscribe', () => {
  it('marks a confirmed contact unsubscribed', async () => {
    const resend = fakeResend();
    expect((await confirm(await confirmToken())).status).toBe(200);
    const res = await unsubscribe(await unsubscribeToken());
    expect(res.status).toBe(200);
    expect(resend.contacts.get('ada@example.com')?.unsubscribed).toBe(true);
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
