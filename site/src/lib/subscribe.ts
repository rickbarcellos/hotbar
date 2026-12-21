import { BodyError, RateLimiter, isEmail, json, readBody } from './http';
import { cancelEmail, emailStatus, optOutContact, sendEmail, unsubscribeContact } from './resend';
import { downloadLinkEmail } from './emails';
import { verifyToken, type Claims, type Purpose } from './token';

type LinkEnv = { RESEND_API_KEY?: string; HOTBAR_LAUNCHED?: string; VERCEL_ENV?: string };
type TokenEnv = { RESEND_API_KEY?: string; CONFIRM_SECRET?: string };
type Actions<P extends Purpose> = { [K in P]: (key: string, token: Claims<K>) => Promise<'done' | 'gone'> };

const FROM = 'Hotbar <hello@gethotbar.app>';
const MAX_TOKEN_CHARS = 512;

export function subscribeHandler(limiter = new RateLimiter(10, 10 * 60_000)) {
  return async (request: Request, env: LinkEnv, ip: string): Promise<Response> => {
    const wait = limiter.retryAfter(ip);
    if (wait) return json(429, { error: 'Too many requests' }, { 'retry-after': String(wait) });
    let body: unknown;
    try {
      body = await readBody(request, 2048);
    } catch (e) {
      return json(e instanceof BodyError ? e.status : 400, { error: (e as Error).message });
    }
    if (!body || typeof body !== 'object' || !('email' in body) || typeof body.email !== 'string') {
      return json(400, { error: 'Invalid email' });
    }
    const email = body.email.trim();
    if (!isEmail(email)) return json(400, { error: 'Invalid email' });
    if (!('intent' in body) || body.intent === 'launch') return json(410, { error: 'Signups are closed' });
    if (body.intent !== 'link' || env.HOTBAR_LAUNCHED !== '1') return json(400, { error: 'Invalid request' });
    if (env.VERCEL_ENV === 'preview' || !env.RESEND_API_KEY) return json(503, { error: 'Unavailable' });
    try {
      await sendEmail(env.RESEND_API_KEY, { from: FROM, to: [email], ...downloadLinkEmail() });
    } catch (e) {
      console.error(`subscribe: ${(e as Error).message}`);
      return json(502, { error: 'Could not send the link' });
    }
    return json(200, { ok: true });
  };
}

function tokenHandler<P extends Exclude<Purpose, 'confirm'>>(limiter: RateLimiter, actions: Actions<P>) {
  const purposes = Object.keys(actions) as P[];
  return async (request: Request, env: TokenEnv, ip: string): Promise<Response> => {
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
    if (!env.RESEND_API_KEY || !env.CONFIRM_SECRET) {
      console.error(`${purposes[0]}: not configured`);
      return json(503, { error: 'Unavailable' });
    }
    for (const purpose of purposes) {
      const verified = await verifyToken(env.CONFIRM_SECRET, purpose, token, Date.now());
      if (!verified.ok) continue;
      try {
        const outcome = await actions[purpose](env.RESEND_API_KEY, verified);
        return outcome === 'done' ? json(200, { ok: true }) : json(410, { error: 'expired' });
      } catch (e) {
        console.error(`${purpose}: ${(e as Error).message}`);
        return json(502, { error: 'Unavailable' });
      }
    }
    return json(400, { error: 'invalid' });
  };
}

export function unsubscribeHandler(limiter = new RateLimiter(10, 10 * 60_000)) {
  return tokenHandler(limiter, {
    unsubscribe: async (key, { email }) => {
      await unsubscribeContact(key, email);
      return 'done';
    },
    optout: async (key, { email }) => {
      await optOutContact(key, email);
      return 'done';
    },
  });
}

export function skipHandler(limiter = new RateLimiter(10, 10 * 60_000)) {
  return tokenHandler(limiter, {
    skip: async (key, { emailId }) => {
      const status = await emailStatus(key, emailId);
      if (status === 'scheduled') await cancelEmail(key, emailId);
      return status === 'sent' ? 'gone' : 'done';
    },
  });
}
