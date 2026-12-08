export type Token = { purpose: 'confirm'; email: string; issuedAt: number } | { purpose: 'unsubscribe'; email: string };
export type Verified = { ok: true; email: string } | { ok: false; reason: 'invalid' | 'expired' };

const CONFIRM_LIFETIME_MS = 24 * 60 * 60_000;
const CLOCK_SKEW_MS = 60_000;
const ISSUED_AT = /^(0|[1-9]\d{0,11})$/;
const INVALID: Verified = { ok: false, reason: 'invalid' };
const utf8 = new TextEncoder();

const encode = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

function decode(text: string): Uint8Array<ArrayBuffer> | null {
  if (!/^[A-Za-z0-9_-]+$/.test(text)) return null;
  try {
    const bytes = Uint8Array.from(atob(text.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
    return encode(bytes) === text ? bytes : null;
  } catch {
    return null;
  }
}

const message = (token: Token) =>
  utf8.encode(token.purpose === 'confirm' ? `confirm\n${token.email}\n${token.issuedAt}` : `unsubscribe\n${token.email}`);

const key = (secret: string) => crypto.subtle.importKey('raw', utf8.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign', 'verify']);

export async function signToken(secret: string, token: Token): Promise<string> {
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', await key(secret), message(token)));
  const email = encode(utf8.encode(token.email));
  return token.purpose === 'confirm' ? `${email}.${token.issuedAt}.${encode(mac)}` : `${email}.${encode(mac)}`;
}

export async function verifyToken(secret: string, purpose: Token['purpose'], raw: string, nowMs: number): Promise<Verified> {
  const parts = raw.split('.');
  if (parts.length !== (purpose === 'confirm' ? 3 : 2)) return INVALID;
  if (purpose === 'confirm' && !ISSUED_AT.test(parts[1])) return INVALID;
  const emailBytes = decode(parts[0]);
  const mac = decode(parts[parts.length - 1]);
  if (!emailBytes || !mac) return INVALID;
  let email: string;
  try {
    email = new TextDecoder('utf-8', { fatal: true }).decode(emailBytes);
  } catch {
    return INVALID;
  }
  const token: Token = purpose === 'confirm' ? { purpose, email, issuedAt: Number(parts[1]) } : { purpose, email };
  if (!(await crypto.subtle.verify('HMAC', await key(secret), mac, message(token)))) return INVALID;
  if (token.purpose === 'confirm') {
    const age = nowMs - token.issuedAt * 1000;
    if (age < -CLOCK_SKEW_MS) return INVALID;
    if (age > CONFIRM_LIFETIME_MS) return { ok: false, reason: 'expired' };
  }
  return { ok: true, email };
}
