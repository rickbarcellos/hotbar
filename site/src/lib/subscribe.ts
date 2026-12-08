import { BodyError, RateLimiter, isEmail, json, readBody } from './http';
import { sendEmail, subscribeContact, unsubscribeContact } from './resend';
import { confirmEmail, downloadLinkEmail, onTheListEmail } from './emails';
import { signToken, verifyToken, type Token } from './token';
import { SITE_URL } from '../config';

export type ListEnv = { RESEND_API_KEY?: string; RESEND_SEGMENT_ID?: string; CONFIRM_SECRET?: string };
type Intent = 'launch' | 'link';
type Configured = Required<ListEnv>;

const FROM = 'Hotbar <hello@gethotbar.app>';
const MAX_TOKEN_CHARS = 512;

export function parseSubscribe(body: unknown): { email: string; intent: Intent } | null {
  if (!body || typeof body !== 'object') return null;
  const { email, intent = 'launch' } = body as Record<string, unknown>;
  const address = typeof email === 'string' ? email.trim() : email;
  if (!isEmail(address) || (intent !== 'launch' && intent !== 'link')) return null;
  return { email: address, intent };
}

const sha256 = async (text: string) =>
  Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))), (b) => b.toString(16).padStart(2, '0')).join('');

const unsubscribeUrl = async (secret: string, email: string) => `${SITE_URL}/unsubscribe#${await signToken(secret, { purpose: 'unsubscribe', email })}`;

async function launchEmail(secret: string, email: string, nowMs: number) {
  const token = await signToken(secret, { purpose: 'confirm', email, issuedAt: Math.floor(nowMs / 1000) });
  return confirmEmail({ confirm: `${SITE_URL}/confirm#${token}`, unsubscribe: await unsubscribeUrl(secret, email) });
}

export function subscribeHandler(limiter = new RateLimiter(10, 10 * 60_000), now = Date.now) {
  return async (request: Request, env: ListEnv, ip: string): Promise<Response> => {
    const wait = limiter.retryAfter(ip);
    if (wait) return json(429, { error: 'Too many requests' }, { 'retry-after': String(wait) });
    let body: unknown;
    try {
      body = await readBody(request, 2048);
    } catch (e) {
      return json(e instanceof BodyError ? e.status : 400, { error: (e as Error).message });
    }
    const input = parseSubscribe(body);
    if (!input) return json(400, { error: 'Invalid email' });
    if (!env.RESEND_API_KEY || (input.intent === 'launch' && (!env.RESEND_SEGMENT_ID || !env.CONFIRM_SECRET))) {
      console.error('subscribe: not configured');
      return json(503, { error: 'Unavailable' });
    }
    try {
      const email = input.intent === 'launch' ? await launchEmail(env.CONFIRM_SECRET!, input.email, now()) : downloadLinkEmail();
      await sendEmail(env.RESEND_API_KEY, { from: FROM, to: [input.email], ...email });
    } catch (e) {
      console.error(`subscribe: ${(e as Error).message}`);
      return json(502, { error: 'Could not subscribe' });
    }
    return json(200, { ok: true });
  };
}

function tokenHandler(
  purpose: Token['purpose'],
  needs: (keyof ListEnv)[],
  limiter: RateLimiter,
  now: () => number,
  act: (env: Configured, email: string) => Promise<void>,
) {
  return async (request: Request, env: ListEnv, ip: string): Promise<Response> => {
    if (request.method !== 'POST') return json(405, { error: 'Method not allowed' }, { allow: 'POST' });
    const wait = limiter.retryAfter(ip);
    if (wait) return json(429, { error: 'Too many requests' }, { 'retry-after': String(wait) });
    let body: unknown;
    try {
      body = await readBody(request, 1024);
    } catch (e) {
      return json(e instanceof BodyError ? e.status : 400, { error: (e as Error).message });
    }
    const token = body && typeof body === 'object' ? (body as Record<string, unknown>).token : undefined;
    if (typeof token !== 'string' || !token || token.length > MAX_TOKEN_CHARS) return json(400, { error: 'invalid' });
    if (needs.some((name) => !env[name])) {
      console.error(`${purpose}: not configured`);
      return json(503, { error: 'Unavailable' });
    }
    const verified = await verifyToken(env.CONFIRM_SECRET!, purpose, token, now());
    if (!verified.ok) return json(verified.reason === 'expired' ? 410 : 400, { error: verified.reason });
    try {
      await act(env as Configured, verified.email);
    } catch (e) {
      console.error(`${purpose}: ${(e as Error).message}`);
      return json(502, { error: 'Unavailable' });
    }
    return json(200, { ok: true });
  };
}

export function confirmHandler(limiter = new RateLimiter(10, 10 * 60_000), now = Date.now) {
  return tokenHandler('confirm', ['RESEND_API_KEY', 'RESEND_SEGMENT_ID', 'CONFIRM_SECRET'], limiter, now, async (env, email) => {
    await subscribeContact(env.RESEND_API_KEY, env.RESEND_SEGMENT_ID, email);
    await sendEmail(env.RESEND_API_KEY, {
      from: FROM,
      to: [email],
      ...onTheListEmail(await unsubscribeUrl(env.CONFIRM_SECRET, email)),
      idempotencyKey: `on-the-list/${await sha256(email.toLowerCase())}`,
    });
  });
}

export function unsubscribeHandler(limiter = new RateLimiter(10, 10 * 60_000)) {
  return tokenHandler('unsubscribe', ['RESEND_API_KEY', 'CONFIRM_SECRET'], limiter, Date.now, (env, email) =>
    unsubscribeContact(env.RESEND_API_KEY, email),
  );
}
