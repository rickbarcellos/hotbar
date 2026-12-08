import { BodyError, RateLimiter, isEmail, json, readBody } from './http';
import { addToSegment, sendEmail } from './resend';
import { downloadLinkEmail } from './emails';

export type SubscribeEnv = { RESEND_API_KEY?: string; RESEND_SEGMENT_ID?: string };
type Intent = 'launch' | 'link';

export function parseSubscribe(body: unknown): { email: string; intent: Intent } | null {
  if (!body || typeof body !== 'object') return null;
  const { email, intent = 'launch' } = body as Record<string, unknown>;
  const address = typeof email === 'string' ? email.trim() : email;
  if (!isEmail(address) || (intent !== 'launch' && intent !== 'link')) return null;
  return { email: address, intent };
}

const FROM = 'Hotbar <hello@gethotbar.app>';

export function subscribeHandler(limiter = new RateLimiter(10, 10 * 60_000)) {
  return async (request: Request, env: SubscribeEnv, ip: string): Promise<Response> => {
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
    if (!env.RESEND_API_KEY || (input.intent === 'launch' && !env.RESEND_SEGMENT_ID)) {
      console.error('subscribe: Resend is not configured');
      return json(503, { error: 'Unavailable' });
    }
    try {
      if (input.intent === 'launch') await addToSegment(env.RESEND_API_KEY, env.RESEND_SEGMENT_ID!, input.email);
      else await sendEmail(env.RESEND_API_KEY, { from: FROM, to: [input.email], ...downloadLinkEmail() });
    } catch (e) {
      console.error(`subscribe: ${(e as Error).message}`);
      return json(502, { error: 'Could not subscribe' });
    }
    return json(200, { ok: true });
  };
}
