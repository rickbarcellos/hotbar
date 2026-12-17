import { afterEach, describe, expect, it, vi } from 'vitest';
import { confirmHandler, subscribeHandler } from '../src/lib/subscribe';
import { RateLimiter } from '../src/lib/http';
import { confirmEmail } from '../src/lib/emails';
import { signToken } from '../src/lib/token';
import { fakeResend } from './fake-resend';
import { post } from './mock-fetch';

const env = { RESEND_API_KEY: 're_test', RESEND_SEGMENT_ID: 'seg_launch', CONFIRM_SECRET: 'test-secret' };
const issuedAt = 1_765_238_400;
const url = 'https://gethotbar.app/api/subscribe';
const handler = () => subscribeHandler(new RateLimiter(10, 600_000), () => issuedAt * 1000 + 999);

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('POST /api/subscribe', () => {
  it('sends the confirm email once and stores nothing until the address confirms', async () => {
    const resend = fakeResend();
    const res = await handler()(post(url, { email: ' ada@example.com ', intent: 'launch' }), env, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
    expect(resend.contacts.size).toBe(0);
    expect(resend.requests).toBe(1);
    expect(resend.sent).toHaveLength(1);
    const confirm = `https://gethotbar.app/confirm#${await signToken(env.CONFIRM_SECRET, { purpose: 'confirm', email: 'ada@example.com', issuedAt })}`;
    const unsubscribe = `https://gethotbar.app/unsubscribe#${await signToken(env.CONFIRM_SECRET, { purpose: 'unsubscribe', email: 'ada@example.com' })}`;
    const [email] = resend.sent;
    expect(email).toMatchObject({ from: 'Hotbar <hello@gethotbar.app>', to: ['ada@example.com'], subject: 'Confirm your email' });
    expect(email.html).toContain(`href="${confirm}"`);
    expect(email.html).toContain(`href="${unsubscribe}"`);
    expect(email.text).toBe(confirmEmail({ confirm, unsubscribe }).text);
  });

  it('joins the list once the link in the confirm email is opened', async () => {
    const resend = fakeResend();
    await handler()(post(url, { email: 'ada@example.com' }), env, '1.1.1.1');
    const token = resend.sent[0].text.match(/\/confirm#(\S+)/)![1];
    const res = await confirmHandler(new RateLimiter(10, 600_000), () => (issuedAt + 3600) * 1000)(post('https://gethotbar.app/api/confirm', { token }), env, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(resend.contacts.get('ada@example.com')).toEqual({ unsubscribed: false, segments: new Set(['seg_launch']) });
    expect(resend.sent.map((e) => e.subject)).toEqual(['Confirm your email', 'You’re on the list']);
  });

  it('accepts a form post without JavaScript', async () => {
    const resend = fakeResend();
    const req = new Request(url, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: 'intent=launch&email=ada%40example.com',
    });
    expect((await handler()(req, env, '1.1.1.1')).status).toBe(200);
    expect(resend.sent.map((e) => e.subject)).toEqual(['Confirm your email']);
  });

  it('emails the download link once, without a list, for the launch-state mobile form', async () => {
    const resend = fakeResend();
    const res = await handler()(post(url, { email: 'ada@example.com', intent: 'link' }), { RESEND_API_KEY: 're_test', HOTBAR_LAUNCHED: '1' }, '1.1.1.1');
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

  it('refuses the download link before launch and sends nothing', async () => {
    const resend = fakeResend();
    const res = await handler()(post(url, { email: 'ada@example.com', intent: 'link' }), { ...env, POSTAL_ADDRESS: '1 Main St' }, '1.1.1.1');
    expect(res.status).toBe(400);
    expect(resend.requests).toBe(0);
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

  it.each(['RESEND_API_KEY', 'RESEND_SEGMENT_ID', 'CONFIRM_SECRET'])('returns 503 for a launch signup without %s', async (name) => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const resend = fakeResend();
    const { [name]: _, ...partial } = env as Record<string, string>;
    const res = await handler()(post(url, { email: 'ada@example.com' }), partial, '1.1.1.1');
    expect(res.status).toBe(503);
    expect(resend.requests).toBe(0);
  });

  it('returns 503 for the download link without RESEND_API_KEY', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const resend = fakeResend();
    const res = await handler()(post(url, { email: 'ada@example.com', intent: 'link' }), { HOTBAR_LAUNCHED: '1' }, '1.1.1.1');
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
