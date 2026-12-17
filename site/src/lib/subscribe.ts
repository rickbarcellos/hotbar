import { BodyError, RateLimiter, isEmail, json, readBody } from './http';
import { cancelEmail, emailStatus, hasContact, optOutContact, sendEmail, subscribeContact, unsubscribeContact } from './resend';
import { confirmEmail, downloadLinkEmail, followUpEmail, onTheListEmail } from './emails';
import { signToken, verifyToken, type Claims, type Purpose } from './token';
import { SITE_URL } from '../config';

export type ListEnv = { RESEND_API_KEY?: string; RESEND_SEGMENT_ID?: string; CONFIRM_SECRET?: string; POSTAL_ADDRESS?: string; HOTBAR_LAUNCHED?: string };
type Intent = 'launch' | 'link';
type Configured = Required<ListEnv>;
type Actions<P extends Purpose> = { [K in P]: (env: Configured, token: Claims<K>) => Promise<'done' | 'gone'> };

const FROM = 'Hotbar <hello@gethotbar.app>';
const MAX_TOKEN_CHARS = 512;
const FOLLOW_UP_DELAY_MS = 48 * 3600_000;

export function parseSubscribe(body: unknown, launched: boolean): { email: string; intent: Intent } | null {
  if (!body || typeof body !== 'object') return null;
  const { email, intent = 'launch' } = body as Record<string, unknown>;
  const address = typeof email === 'string' ? email.trim() : email;
  if (!isEmail(address) || (intent !== 'launch' && !(launched && intent === 'link'))) return null;
  return { email: address, intent };
}

const sha256 = async (text: string) =>
  Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))), (b) => b.toString(16).padStart(2, '0')).join('');

const unsubscribeUrl = async (secret: string, email: string) => `${SITE_URL}/unsubscribe#${await signToken(secret, { purpose: 'unsubscribe', email })}`;
const skipUrl = async (secret: string, emailId: string) => `${SITE_URL}/skip#${await signToken(secret, { purpose: 'skip', emailId })}`;

async function launchEmail(secret: string, email: string, nowMs: number) {
  const token = await signToken(secret, { purpose: 'confirm', email, issuedAt: Math.floor(nowMs / 1000) });
  return confirmEmail({ confirm: `${SITE_URL}/confirm#${token}`, unsubscribe: await unsubscribeUrl(secret, email) });
}

async function scheduleFollowUp(env: ListEnv, email: string, nowMs: number): Promise<string | null> {
  const address = env.POSTAL_ADDRESS?.trim();
  if (!address || !env.RESEND_API_KEY || !env.CONFIRM_SECRET) return null;
  try {
    if (await hasContact(env.RESEND_API_KEY, email)) return null;
    const optout = await signToken(env.CONFIRM_SECRET, { purpose: 'optout', email });
    return await sendEmail(env.RESEND_API_KEY, {
      from: 'Rick at Hotbar <hello@gethotbar.app>',
      to: [email],
      replyTo: 'hello@gethotbar.app',
      ...followUpEmail({ unsubscribe: `${SITE_URL}/unsubscribe#${optout}`, address }),
      scheduledAt: new Date(nowMs + FOLLOW_UP_DELAY_MS).toISOString(),
      idempotencyKey: `follow-up/${await sha256(email.toLowerCase())}`,
    });
  } catch (e) {
    console.error(`follow-up: ${(e as Error).message}`);
    return null;
  }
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
    const input = parseSubscribe(body, env.HOTBAR_LAUNCHED === '1');
    if (!input) return json(400, { error: 'Invalid email' });
    if (!env.RESEND_API_KEY || (input.intent === 'launch' && (!env.RESEND_SEGMENT_ID || !env.CONFIRM_SECRET))) {
      console.error('subscribe: not configured');
      return json(503, { error: 'Unavailable' });
    }
    const nowMs = now();
    const followUp = input.intent === 'link' ? await scheduleFollowUp(env, input.email, nowMs) : null;
    try {
      const email =
        input.intent === 'launch'
          ? await launchEmail(env.CONFIRM_SECRET!, input.email, nowMs)
          : downloadLinkEmail(followUp ? await skipUrl(env.CONFIRM_SECRET!, followUp) : undefined);
      await sendEmail(env.RESEND_API_KEY, { from: FROM, to: [input.email], ...email });
    } catch (e) {
      console.error(`subscribe: ${(e as Error).message}`);
      if (followUp) await cancelEmail(env.RESEND_API_KEY, followUp).catch((error: Error) => console.error(`follow-up: ${error.message}`));
      return json(502, { error: 'Could not subscribe' });
    }
    return json(200, { ok: true });
  };
}

function tokenHandler<P extends Purpose>(needs: (keyof ListEnv)[], limiter: RateLimiter, now: () => number, actions: Actions<P>) {
  const purposes = Object.keys(actions) as P[];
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
      console.error(`${purposes[0]}: not configured`);
      return json(503, { error: 'Unavailable' });
    }
    for (const purpose of purposes) {
      const verified = await verifyToken(env.CONFIRM_SECRET!, purpose, token, now());
      if (!verified.ok) {
        if (verified.reason === 'expired') return json(410, { error: 'expired' });
        continue;
      }
      try {
        const outcome = await actions[purpose](env as Configured, verified);
        return outcome === 'done' ? json(200, { ok: true }) : json(410, { error: 'expired' });
      } catch (e) {
        console.error(`${purpose}: ${(e as Error).message}`);
        return json(502, { error: 'Unavailable' });
      }
    }
    return json(400, { error: 'invalid' });
  };
}

export function confirmHandler(limiter = new RateLimiter(10, 10 * 60_000), now = Date.now) {
  return tokenHandler(['RESEND_API_KEY', 'RESEND_SEGMENT_ID', 'CONFIRM_SECRET'], limiter, now, {
    confirm: async (env, { email }) => {
      await subscribeContact(env.RESEND_API_KEY, env.RESEND_SEGMENT_ID, email);
      await sendEmail(env.RESEND_API_KEY, {
        from: FROM,
        to: [email],
        ...onTheListEmail(await unsubscribeUrl(env.CONFIRM_SECRET, email)),
        idempotencyKey: `on-the-list/${await sha256(email.toLowerCase())}`,
      });
      return 'done';
    },
  });
}

export function unsubscribeHandler(limiter = new RateLimiter(10, 10 * 60_000)) {
  return tokenHandler(['RESEND_API_KEY', 'CONFIRM_SECRET'], limiter, Date.now, {
    unsubscribe: async (env, { email }) => {
      await unsubscribeContact(env.RESEND_API_KEY, email);
      return 'done';
    },
    optout: async (env, { email }) => {
      await optOutContact(env.RESEND_API_KEY, email);
      return 'done';
    },
  });
}

export function skipHandler(limiter = new RateLimiter(10, 10 * 60_000)) {
  return tokenHandler(['RESEND_API_KEY', 'CONFIRM_SECRET'], limiter, Date.now, {
    skip: async (env, { emailId }) => {
      const status = await emailStatus(env.RESEND_API_KEY, emailId);
      if (status === 'scheduled') await cancelEmail(env.RESEND_API_KEY, emailId);
      return status === 'sent' ? 'gone' : 'done';
    },
  });
}
