import { BodyError, RateLimiter, isEmail, json, readBody } from './http';
import { addToSegment, sendEmail } from './resend';
import { BREW_COMMAND, DOWNLOAD_URL } from '../config';

export type SubscribeEnv = { RESEND_API_KEY?: string; RESEND_AUDIENCE_ID?: string };
type Intent = 'launch' | 'link';

export function parseSubscribe(body: unknown): { email: string; intent: Intent } | null {
  if (!body || typeof body !== 'object') return null;
  const { email, intent = 'launch' } = body as Record<string, unknown>;
  const address = typeof email === 'string' ? email.trim() : email;
  if (!isEmail(address) || (intent !== 'launch' && intent !== 'link')) return null;
  return { email: address, intent };
}

export const linkEmail = (to: string) => ({
  from: 'Hotbar <hello@gethotbar.app>',
  to: [to],
  subject: 'Hotbar for Mac',
  text: `Here’s Hotbar for Mac:\n\n${DOWNLOAD_URL}\n\nOr install it with Homebrew:\n${BREW_COMMAND}\n\nmacOS 26+ on Apple silicon. Free and open source.\n`,
});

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
    if (!env.RESEND_API_KEY || (input.intent === 'launch' && !env.RESEND_AUDIENCE_ID)) {
      console.error('subscribe: Resend is not configured');
      return json(503, { error: 'Unavailable' });
    }
    try {
      if (input.intent === 'launch') await addToSegment(env.RESEND_API_KEY, env.RESEND_AUDIENCE_ID!, input.email);
      else await sendEmail(env.RESEND_API_KEY, linkEmail(input.email));
    } catch (e) {
      console.error(`subscribe: ${(e as Error).message}`);
      return json(502, { error: 'Could not subscribe' });
    }
    return json(200, { ok: true });
  };
}
