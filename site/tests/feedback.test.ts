import { afterEach, describe, expect, it, vi } from 'vitest';
import { feedbackHandler, LINEAR_LABELS, LINEAR_TEAM_ID, MAX_BODY_BYTES } from '../src/lib/feedback';
import { RateLimiter } from '../src/lib/http';
import { mockFetch, post, reply, type Call } from './mock-fetch';

const env = { RESEND_API_KEY: 're_test', LINEAR_API_KEY: 'lin_test' };
const url = 'https://gethotbar.app/api/feedback';
const bug = {
  kind: 'bug',
  message: 'Shelf flickers on the second display\nIt happens after waking from sleep.',
  email: 'ada@example.com',
  version: { app: '1.0 (12)', macos: '26.2', model: 'Mac16,1' },
};

const isEmail = (c: Call) => c.url === 'https://api.resend.com/emails';
const isLinear = (c: Call) => c.url === 'https://api.linear.app/graphql';
const emailOk = (c: Call) => (isEmail(c) ? reply(200, { id: 'email_1' }) : undefined);
const emailFails = (status: number) => (c: Call) => (isEmail(c) ? reply(status, { message: 'quota' }) : undefined);
const backlogOk = (c: Call) =>
  isLinear(c) && c.body.query.includes('Backlog') ? reply(200, { data: { team: { states: { nodes: [{ id: 'state-backlog' }] } } } }) : undefined;
const createOk = (c: Call) =>
  isLinear(c) && c.body.query.includes('issueCreate') ? reply(200, { data: { issueCreate: { success: true, issue: { identifier: 'HOT-42' } } } }) : undefined;
const linearFails = (c: Call) => (isLinear(c) ? reply(200, { errors: [{ message: 'Usage limit exceeded' }] }) : undefined);

const handler = () => feedbackHandler(new RateLimiter(5, 600_000), () => 'K7Q2MX');

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('POST /api/feedback', () => {
  it('emails hello@ and opens a HOT Backlog issue that share one short id', async () => {
    const calls = mockFetch(emailOk, backlogOk, createOk);
    const res = await handler()(post(url, bug), env, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true, id: 'K7Q2MX' });

    const email = calls.find(isEmail)!;
    expect(email.headers.authorization).toBe('Bearer re_test');
    expect(email.headers['idempotency-key']).toBe('feedback-K7Q2MX');
    expect(email.body.to).toEqual(['hello@gethotbar.app']);
    expect(email.body.reply_to).toBe('ada@example.com');
    expect(email.body.subject).toBe('[K7Q2MX] Bug: Shelf flickers on the second display');
    expect(email.body.text).toContain('Version: Hotbar 1.0 (12) · macOS 26.2 · Mac16,1');

    const lookup = calls.find((c) => isLinear(c) && c.body.query.includes('Backlog'))!;
    expect(lookup.headers.authorization).toBe('lin_test');
    expect(lookup.body.variables).toEqual({ teamId: LINEAR_TEAM_ID });
    const create = calls.find((c) => isLinear(c) && c.body.query.includes('issueCreate'))!;
    const input = create.body.variables.input;
    expect(input).toMatchObject({ teamId: LINEAR_TEAM_ID, stateId: 'state-backlog', title: 'Shelf flickers on the second display' });
    expect(input.labelIds).toEqual([LINEAR_LABELS.customerFeedback, LINEAR_LABELS.bug]);
    expect(input.description).toContain('**Feedback id:** K7Q2MX');
    expect(input.description).toContain('**Reply to:** ada@example.com');
  });

  it('maps Idea to the Feature label and leaves out the reply address when none is given', async () => {
    const calls = mockFetch(emailOk, backlogOk, createOk);
    const res = await handler()(post(url, { kind: 'Idea', message: 'Let me pin a page' }), env, '1.1.1.1');
    expect(res.status).toBe(200);
    const input = calls.find((c) => isLinear(c) && c.body.query.includes('issueCreate'))!.body.variables.input;
    expect(input.labelIds).toEqual([LINEAR_LABELS.customerFeedback, LINEAR_LABELS.feature]);
    const email = calls.find(isEmail)!;
    expect(email.body.reply_to).toBeUndefined();
    expect(email.body.subject).toBe('[K7Q2MX] Idea: Let me pin a page');
  });

  it('still opens the issue and returns the id when Resend refuses', async () => {
    const error = vi.spyOn(console, 'error').mockImplementation(() => {});
    const calls = mockFetch(emailFails(429), backlogOk, createOk);
    const res = await handler()(post(url, bug), env, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true, id: 'K7Q2MX' });
    expect(calls.some((c) => isLinear(c) && c.body.query.includes('issueCreate'))).toBe(true);
    expect(error).toHaveBeenCalledWith(expect.stringContaining('feedback K7Q2MX: email failed'));
  });

  it('still sends the email and returns the id when Linear refuses', async () => {
    const error = vi.spyOn(console, 'error').mockImplementation(() => {});
    const calls = mockFetch(emailOk, linearFails);
    const res = await handler()(post(url, bug), env, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true, id: 'K7Q2MX' });
    expect(calls.filter(isEmail)).toHaveLength(1);
    expect(error).toHaveBeenCalledWith(expect.stringContaining('feedback K7Q2MX: issue failed: Linear failed: 200 Usage limit exceeded'));
  });

  it('returns an error only when both deliveries fail', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    mockFetch(emailFails(500), (c) => (isLinear(c) ? reply(503) : undefined));
    const res = await handler()(post(url, bug), env, '1.1.1.1');
    expect(res.status).toBe(502);
    expect(await res.json()).toEqual({ error: 'Could not deliver feedback' });
  });

  it('treats a missing key as a failed delivery and keeps the other', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const calls = mockFetch(emailOk);
    const res = await handler()(post(url, bug), { RESEND_API_KEY: 're_test' }, '1.1.1.1');
    expect(res.status).toBe(200);
    expect(calls.every(isEmail)).toBe(true);

    mockFetch();
    const none = await handler()(post(url, bug), {}, '1.1.1.1');
    expect(none.status).toBe(502);
  });

  it('looks the Backlog state up once per instance', async () => {
    const calls = mockFetch(emailOk, backlogOk, createOk);
    const handle = handler();
    await handle(post(url, bug), env, '1.1.1.1');
    await handle(post(url, bug), env, '1.1.1.1');
    expect(calls.filter((c) => isLinear(c) && c.body.query.includes('Backlog'))).toHaveLength(1);
    expect(calls.filter((c) => isLinear(c) && c.body.query.includes('issueCreate'))).toHaveLength(2);
  });

  it.each([
    ['an unknown kind', { kind: 'praise', message: 'Nice' }, 'kind must be idea or bug'],
    ['an empty message', { kind: 'bug', message: '   ' }, 'message is required'],
    ['a message over 5000 characters', { kind: 'bug', message: 'x'.repeat(5001) }, 'message is longer than 5000 characters'],
    ['a bad email', { kind: 'bug', message: 'Hi', email: 'not-an-email' }, 'email is not valid'],
    ['incomplete version info', { kind: 'bug', message: 'Hi', version: { app: '1.0' } }, 'version must have app, macos and model'],
    ['an array', [1, 2], 'Expected a JSON object'],
  ])('rejects %s with 400 and calls nothing', async (_, body, error) => {
    const calls = mockFetch();
    const res = await handler()(post(url, body), env, '1.1.1.1');
    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({ error });
    expect(calls).toHaveLength(0);
  });

  it('rejects malformed JSON with 400', async () => {
    mockFetch();
    const res = await handler()(post(url, '{"kind":'), env, '1.1.1.1');
    expect(res.status).toBe(400);
  });

  it('caps the body size at 16 KiB', async () => {
    const calls = mockFetch();
    const big = { kind: 'bug', message: 'x', padding: 'y'.repeat(MAX_BODY_BYTES) };
    const res = await handler()(post(url, big), env, '1.1.1.1');
    expect(res.status).toBe(413);
    expect(calls).toHaveLength(0);
  });

  it('rate-limits per IP', async () => {
    mockFetch(emailOk, backlogOk, createOk);
    const handle = feedbackHandler(new RateLimiter(2, 600_000), () => 'K7Q2MX');
    expect((await handle(post(url, bug), env, '9.9.9.9')).status).toBe(200);
    expect((await handle(post(url, bug), env, '9.9.9.9')).status).toBe(200);
    const limited = await handle(post(url, bug), env, '9.9.9.9');
    expect(limited.status).toBe(429);
    expect(Number(limited.headers.get('retry-after'))).toBeGreaterThan(0);
    expect((await handle(post(url, bug), env, '8.8.8.8')).status).toBe(200);
  });
});
