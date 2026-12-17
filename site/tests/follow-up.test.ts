import { afterEach, describe, expect, it, vi } from 'vitest';
import { confirmHandler, skipHandler, subscribeHandler, unsubscribeHandler } from '../src/lib/subscribe';
import { RateLimiter } from '../src/lib/http';
import { downloadLinkEmail } from '../src/lib/emails';
import { signToken, verifyToken } from '../src/lib/token';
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

describe('POST /api/subscribe for the download link, with a follow-up', () => {
  const nowMs = 1_765_238_400_999;
  const address = '1 Infinite Loop, Cupertino, CA 95014';
  const full = { RESEND_API_KEY: 're_test', RESEND_SEGMENT_ID: 'seg_launch', CONFIRM_SECRET: 'test-secret' };
  const withAddress = { ...full, POSTAL_ADDRESS: ` ${address} ` };
  const subscribe = (e: Record<string, string>, body: unknown = { email: 'ada@example.com', intent: 'link' }, at = nowMs) =>
    subscribeHandler(new RateLimiter(100, 600_000), () => at)(post('https://gethotbar.app/api/subscribe', body), { ...e, HOTBAR_LAUNCHED: '1' }, '1.1.1.1');
  const failing = (match: (method: string, path: string, body: any) => boolean, status = 500) => (method: string, path: string, body: any) =>
    match(method, path, body) ? status : undefined;
  const isLink = (method: string, path: string, body: any) => method === 'POST' && path === '/emails' && !body.scheduled_at;
  const isSchedule = (method: string, path: string, body: any) => method === 'POST' && path === '/emails' && Boolean(body.scheduled_at);

  function expectPlainLink(resend: ReturnType<typeof fakeResend>) {
    expect(resend.scheduled.size).toBe(0);
    expect(resend.sent).toHaveLength(1);
    expect(resend.sent[0]).toMatchObject({ from: 'Hotbar <hello@gethotbar.app>', to: ['ada@example.com'], ...downloadLinkEmail() });
  }

  it('sends only the link, as today, while no postal address is set', async () => {
    const resend = fakeResend();
    expect((await subscribe(full)).status).toBe(200);
    expect(resend.requests).toBe(1);
    expectPlainLink(resend);
    expect(resend.sent[0].text).toContain('Sent once, because you asked at gethotbar.app.');
  });

  it('treats a blank postal address as unset', async () => {
    const resend = fakeResend();
    expect((await subscribe({ ...full, POSTAL_ADDRESS: '  ' })).status).toBe(200);
    expect(resend.requests).toBe(1);
    expectPlainLink(resend);
  });

  it('sends only the link without CONFIRM_SECRET, because nothing could sign the skip and unsubscribe links', async () => {
    const resend = fakeResend();
    expect((await subscribe({ RESEND_API_KEY: 're_test', POSTAL_ADDRESS: address })).status).toBe(200);
    expect(resend.requests).toBe(1);
    expectPlainLink(resend);
  });

  it('schedules one follow-up from Rick 48 hours out and links the download email to skip it', async () => {
    const resend = fakeResend();
    const res = await subscribe(withAddress);
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
    expect(resend.contacts.size).toBe(0);
    expect([...resend.scheduled.keys()]).toHaveLength(1);
    const [[id, followUp]] = [...resend.scheduled];
    expect(followUp.status).toBe('scheduled');
    expect(followUp.email).toMatchObject({
      from: 'Rick at Hotbar <hello@gethotbar.app>',
      to: ['ada@example.com'],
      reply_to: 'hello@gethotbar.app',
      subject: 'How’s Hotbar working for you?',
      scheduled_at: new Date(nowMs + 48 * 3600_000).toISOString(),
    });
    const optout = followUp.email.text.match(/\/unsubscribe#(\S+)/)![1];
    expect(await verifyToken(full.CONFIRM_SECRET, 'optout', optout, nowMs)).toEqual({ ok: true, email: 'ada@example.com' });
    expect(followUp.email.html).toContain(`href="https://gethotbar.app/unsubscribe#${optout}"`);
    for (const part of [followUp.email.html!, followUp.email.text]) {
      expect(part).toContain(address);
      expect(part).not.toContain(` ${address} `);
    }

    expect(resend.sent).toHaveLength(1);
    const [link] = resend.sent;
    expect(link).toMatchObject({ from: 'Hotbar <hello@gethotbar.app>', to: ['ada@example.com'], subject: 'Your Hotbar download link' });
    const skip = link.text.match(/\/skip#(\S+)/)![1];
    expect(await verifyToken(full.CONFIRM_SECRET, 'skip', skip, nowMs)).toEqual({ ok: true, emailId: id });
    expect(link.html).toContain(`href="https://gethotbar.app/skip#${skip}"`);
    expect(link.text).toContain(`You asked at gethotbar.app.\nRick follows up once, in two days. Skip it: https://gethotbar.app/skip#${skip}`);
    expect(link.text).not.toContain('Sent once');
  });

  it('cancels the follow-up through the skip link in the download email', async () => {
    const resend = fakeResend();
    await subscribe(withAddress);
    const token = resend.sent[0].text.match(/\/skip#(\S+)/)![1];
    expect((await skip(token, full)).status).toBe(200);
    expect([...resend.scheduled.values()].map((s) => s.status)).toEqual(['canceled']);
  });

  it('cancels the follow-up and answers 502 when the download email fails', async () => {
    quiet();
    const resend = fakeResend();
    resend.fail = failing(isLink);
    expect((await subscribe(withAddress)).status).toBe(502);
    expect(resend.sent).toHaveLength(0);
    expect([...resend.scheduled.values()].map((s) => s.status)).toEqual(['canceled']);
    expect(resend.cancels).toBe(1);
  });

  it('still answers 502 when the cancel fails too', async () => {
    const errors = quiet();
    const resend = fakeResend();
    resend.fail = failing((method, path, body) => isLink(method, path, body) || path.endsWith('/cancel'));
    expect((await subscribe(withAddress)).status).toBe(502);
    expect(resend.cancels).toBe(1);
    expect([...resend.scheduled.values()].map((s) => s.status)).toEqual(['scheduled']);
    expect(errors).toHaveBeenCalledWith(expect.stringMatching(/^follow-up: /));
  });

  it.each([
    ['the contact lookup fails', failing((method, path) => method === 'GET' && path.startsWith('/contacts/'))],
    ['scheduling fails', failing(isSchedule)],
    ['scheduling conflicts', failing(isSchedule, 409)],
  ])('sends the plain download email when %s', async (_, fail) => {
    quiet();
    const resend = fakeResend();
    resend.fail = fail;
    expect((await subscribe(withAddress)).status).toBe(200);
    expectPlainLink(resend);
  });

  it('schedules one follow-up when the same address asks twice in a day', async () => {
    const resend = fakeResend();
    expect((await subscribe(withAddress)).status).toBe(200);
    expect((await subscribe(withAddress, undefined, nowMs + 60_000)).status).toBe(200);
    expect(resend.scheduled.size).toBe(1);
    expect(resend.sent.map((e) => e.text.includes('/skip#'))).toEqual([true, false]);
  });

  it('never follows up with an address already on the launch list', async () => {
    const resend = fakeResend();
    resend.contacts.set('ada@example.com', { unsubscribed: false, segments: new Set(['seg_launch']) });
    expect((await subscribe(withAddress)).status).toBe(200);
    expectPlainLink(resend);
  });

  it('never follows up again after the follow-up’s unsubscribe link', async () => {
    const resend = fakeResend();
    expect((await unsubscribe(await optoutToken())).status).toBe(200);
    expect((await subscribe(withAddress, undefined, nowMs + 3 * 24 * 3600_000)).status).toBe(200);
    expectPlainLink(resend);
  });

  it('schedules nothing for a launch signup or its confirmation', async () => {
    const resend = fakeResend();
    expect((await subscribe(withAddress, { email: 'ada@example.com', intent: 'launch' })).status).toBe(200);
    const token = resend.sent[0].text.match(/\/confirm#(\S+)/)![1];
    expect((await confirmHandler(new RateLimiter(100, 600_000), () => nowMs + 60_000)(post('https://gethotbar.app/api/confirm', { token }), withAddress, '1.1.1.1')).status).toBe(200);
    expect(resend.sent.map((e) => e.subject)).toEqual(['Confirm your email', 'You’re on the list']);
    expect(resend.scheduled.size).toBe(0);
  });
});
