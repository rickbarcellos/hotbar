import { afterEach, describe, expect, it, vi } from 'vitest';
import { skipHandler, subscribeHandler, unsubscribeHandler } from '../src/lib/subscribe';
import { RateLimiter } from '../src/lib/http';
import { downloadLinkEmail } from '../src/lib/emails';
import { signToken } from '../src/lib/token';
import { fakeResend } from './fake-resend';
import { post } from './mock-fetch';

const env = { RESEND_API_KEY: 're_test', CONFIRM_SECRET: 'test-secret' };
const skipUrl = 'https://gethotbar.app/api/skip';
const unsubscribeUrl = 'https://gethotbar.app/api/unsubscribe';
const followUp = { from: 'Rick at Hotbar <hello@gethotbar.app>', to: ['ada@example.com'], subject: 'How’s Hotbar working for you?', text: '', scheduled_at: '2026-12-11T15:00:00.000Z' };
const skipToken = (emailId = 'email_7', secret = env.CONFIRM_SECRET) => signToken(secret, { purpose: 'skip', emailId });
const optoutToken = (email = 'ada@example.com', secret = env.CONFIRM_SECRET) => signToken(secret, { purpose: 'optout', email });
const skip = (token: string, e: Record<string, string> = env) => skipHandler(new RateLimiter(100, 600_000))(post(skipUrl, { token }), e, '1.1.1.1');
const unsubscribe = (token: string) => unsubscribeHandler(new RateLimiter(100, 600_000))(post(unsubscribeUrl, { token }), env, '1.1.1.1');
const quiet = () => vi.spyOn(console, 'error').mockImplementation(() => {});

function scheduledFollowUp() {
  const resend = fakeResend();
  resend.scheduled.set('email_7', { email: followUp, status: 'scheduled' });
  return resend;
}

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('POST /api/skip', () => {
  it('cancels the scheduled follow-up once, and answers 200 again without a second cancel', async () => {
    const resend = scheduledFollowUp();
    const token = await skipToken();
    for (let i = 0; i < 2; i++) {
      const res = await skip(token);
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ ok: true });
    }
    expect(resend.scheduled.get('email_7')?.status).toBe('canceled');
    expect(resend.cancels).toBe(1);
    expect(resend.sent).toHaveLength(0);
  });

  it('answers 410 once the follow-up has gone out, and cancels nothing', async () => {
    const resend = scheduledFollowUp();
    resend.scheduled.get('email_7')!.status = 'sent';
    const res = await skip(await skipToken());
    expect(res.status).toBe(410);
    expect(await res.json()).toEqual({ error: 'expired' });
    expect(resend.cancels).toBe(0);
  });

  it('answers 410 for an email Resend no longer knows', async () => {
    const resend = scheduledFollowUp();
    expect((await skip(await skipToken('email_404'))).status).toBe(410);
    expect(resend.cancels).toBe(0);
  });

  it('answers 400 for forged, tampered and other-purpose tokens and touches nothing', async () => {
    const resend = scheduledFollowUp();
    const [id, mac] = (await skipToken()).split('.');
    const [otherId] = (await skipToken('email_8')).split('.');
    for (const token of [
      await skipToken('email_7', 'other-secret'),
      `${otherId}.${mac}`,
      `${id}.${mac[0] === 'A' ? 'B' : 'A'}${mac.slice(1)}`,
      await signToken(env.CONFIRM_SECRET, { purpose: 'confirm', email: 'email_7', issuedAt: Math.floor(Date.now() / 1000) }),
      await signToken(env.CONFIRM_SECRET, { purpose: 'unsubscribe', email: 'email_7' }),
      await optoutToken('email_7'),
    ]) {
      const res = await skip(token);
      expect(res.status).toBe(400);
      expect(await res.json()).toEqual({ error: 'invalid' });
    }
    expect(resend.requests).toBe(0);
    expect(resend.scheduled.get('email_7')?.status).toBe('scheduled');
  });

  it('answers GET with 405 and touches nothing, even with a valid token in the URL', async () => {
    const resend = scheduledFollowUp();
    for (const url of [skipUrl, `${skipUrl}?token=${encodeURIComponent(await skipToken())}`]) {
      const res = await skipHandler(new RateLimiter(100, 600_000))(new Request(url), env, '1.1.1.1');
      expect(res.status).toBe(405);
      expect(res.headers.get('allow')).toBe('POST');
    }
    expect(resend.requests).toBe(0);
  });

  it.each(['RESEND_API_KEY', 'CONFIRM_SECRET'])('answers 503 without %s', async (name) => {
    quiet();
    const resend = scheduledFollowUp();
    const { [name]: _, ...partial } = env as Record<string, string>;
    expect((await skip(await skipToken(), partial)).status).toBe(503);
    expect(resend.requests).toBe(0);
  });

  it('answers 502 when Resend fails, and the follow-up stays scheduled', async () => {
    quiet();
    const resend = scheduledFollowUp();
    resend.outage = 500;
    expect((await skip(await skipToken())).status).toBe(502);
    expect(resend.scheduled.get('email_7')?.status).toBe('scheduled');
  });
});

describe('POST /api/unsubscribe from the follow-up', () => {
  it('records an address with no contact as unsubscribed, on no list', async () => {
    const resend = fakeResend();
    const token = await optoutToken();
    for (let i = 0; i < 2; i++) expect((await unsubscribe(token)).status).toBe(200);
    expect(resend.contacts).toEqual(new Map([['ada@example.com', { unsubscribed: true, segments: new Set() }]]));
  });

  it('unsubscribes a contact already on the launch list and keeps its segments', async () => {
    const resend = fakeResend();
    resend.contacts.set('ada@example.com', { unsubscribed: false, segments: new Set(['seg_launch']) });
    expect((await unsubscribe(await optoutToken())).status).toBe(200);
    expect(resend.contacts.get('ada@example.com')).toEqual({ unsubscribed: true, segments: new Set(['seg_launch']) });
  });

  it('answers 400 for a skip token and touches nothing', async () => {
    const resend = fakeResend();
    expect((await unsubscribe(await skipToken('ada@example.com'))).status).toBe(400);
    expect(resend.requests).toBe(0);
  });

  it('answers 502 when Resend fails', async () => {
    quiet();
    const resend = fakeResend();
    resend.outage = 500;
    expect((await unsubscribe(await optoutToken())).status).toBe(502);
  });
});

describe('POST /api/subscribe for the download link', () => {
  const settings = { ...env, RESEND_SEGMENT_ID: 'seg_launch', HOTBAR_LAUNCHED: '1', POSTAL_ADDRESS: 'Test address' };
  const subscribe = (config: Record<string, string | undefined>) => subscribeHandler()(
    post('https://gethotbar.app/api/subscribe', { email: ' ada@example.com ', intent: 'link' }), config, '1.1.1.1',
  );

  it.each([undefined, '', '  ', 'Test address'])('sends just the requested link with POSTAL_ADDRESS=%j', async (address) => {
    const resend = fakeResend();
    const res = await subscribe({ ...settings, POSTAL_ADDRESS: address });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
    expect(resend.requests).toBe(1);
    expect(resend.scheduled.size).toBe(0);
    expect(resend.contacts.size).toBe(0);
    expect(resend.sent).toEqual([{ from: 'Hotbar <hello@gethotbar.app>', to: ['ada@example.com'], ...downloadLinkEmail() }]);
    for (const part of [resend.sent[0].html, resend.sent[0].text]) {
      expect(part).toContain('Sent once, because you asked at gethotbar.app.');
      expect(part).not.toMatch(/follow.?up|skip|subscribe|confirm|two days|star on|x\.com/i);
    }
  });

  it.each([true, false])('leaves contacts alone across repeated requests (unsubscribed=%j)', async (unsubscribed) => {
    const resend = fakeResend();
    resend.contacts.set('ada@example.com', { unsubscribed, segments: new Set(['seg_launch']) });
    for (let i = 0; i < 2; i++) expect((await subscribe(settings)).status).toBe(200);
    expect(resend.contacts.get('ada@example.com')).toEqual({ unsubscribed, segments: new Set(['seg_launch']) });
    expect(resend.sent).toHaveLength(2);
    expect(resend.requests).toBe(2);
    expect(resend.scheduled.size).toBe(0);
  });

  it('never follows up again after the follow-up’s unsubscribe link', async () => {
    const resend = fakeResend();
    expect((await unsubscribe(await optoutToken())).status).toBe(200);
    expect((await subscribe(settings)).status).toBe(200);
    expect(resend.sent).toHaveLength(1);
    expect(resend.scheduled.size).toBe(0);
    expect(resend.contacts.get('ada@example.com')).toEqual({ unsubscribed: true, segments: new Set() });
  });

  it('neither schedules nor cancels mail when delivery fails', async () => {
    quiet();
    const resend = scheduledFollowUp();
    resend.outage = 500;
    expect((await subscribe(settings)).status).toBe(502);
    expect(resend.requests).toBe(1);
    expect(resend.sent).toHaveLength(0);
    expect(resend.scheduled.get('email_7')?.status).toBe('scheduled');
  });
});
