type Payloads = {
  confirm: { email: string; issuedAt: number };
  unsubscribe: { email: string };
  optout: { email: string };
  skip: { emailId: string };
};
export type Purpose = keyof Payloads;
export type Token = { [P in Purpose]: { purpose: P } & Payloads[P] }[Purpose];
export type Claims<P extends Purpose> = Omit<Payloads[P], 'issuedAt'>;
export type Verified<P extends Purpose = Purpose> = ({ ok: true } & Claims<P>) | { ok: false; reason: 'invalid' | 'expired' };

const CONFIRM_LIFETIME_MS = 24 * 60 * 60_000;
const CLOCK_SKEW_MS = 60_000;
const ISSUED_AT = /^(0|[1-9]\d{0,11})$/;
const INVALID = { ok: false, reason: 'invalid' } as const;
const SUBJECT = { confirm: 'email', unsubscribe: 'email', optout: 'email', skip: 'emailId' } as const;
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

const message = (purpose: Purpose, subject: string, issuedAt?: number) =>
  utf8.encode([purpose, subject, ...(issuedAt === undefined ? [] : [issuedAt])].join('\n'));

const key = (secret: string) => crypto.subtle.importKey('raw', utf8.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign', 'verify']);

export async function signToken(secret: string, token: Token): Promise<string> {
  const subject = 'emailId' in token ? token.emailId : token.email;
  const issuedAt = 'issuedAt' in token ? token.issuedAt : undefined;
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', await key(secret), message(token.purpose, subject, issuedAt)));
  return [encode(utf8.encode(subject)), ...(issuedAt === undefined ? [] : [issuedAt]), encode(mac)].join('.');
}

export async function verifyToken<P extends Purpose>(secret: string, purpose: P, raw: string, nowMs: number): Promise<Verified<P>> {
  const timed = purpose === 'confirm';
  const parts = raw.split('.');
  if (parts.length !== (timed ? 3 : 2)) return INVALID;
  if (timed && !ISSUED_AT.test(parts[1])) return INVALID;
  const subjectBytes = decode(parts[0]);
  const mac = decode(parts[parts.length - 1]);
  if (!subjectBytes || !mac) return INVALID;
  let subject: string;
  try {
    subject = new TextDecoder('utf-8', { fatal: true }).decode(subjectBytes);
  } catch {
    return INVALID;
  }
  const issuedAt = timed ? Number(parts[1]) : undefined;
  if (!(await crypto.subtle.verify('HMAC', await key(secret), mac, message(purpose, subject, issuedAt)))) return INVALID;
  if (issuedAt !== undefined) {
    const age = nowMs - issuedAt * 1000;
    if (age < -CLOCK_SKEW_MS) return INVALID;
    if (age > CONFIRM_LIFETIME_MS) return { ok: false, reason: 'expired' };
  }
  return { ok: true, [SUBJECT[purpose]]: subject } as Verified<P>;
}
