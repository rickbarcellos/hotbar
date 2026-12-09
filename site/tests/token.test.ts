import { describe, expect, it } from 'vitest';
import { signToken, verifyToken } from '../src/lib/token';

const secret = 'test-secret';
const issuedAt = 1_765_238_400;
const at = (seconds: number) => (issuedAt + seconds) * 1000;
const confirm = (email = 'ada@example.com', s = secret, when = issuedAt) => signToken(s, { purpose: 'confirm', email, issuedAt: when });
const unsubscribe = (email = 'ada@example.com', s = secret) => signToken(s, { purpose: 'unsubscribe', email });
const flipFirst = (text: string) => (text[0] === 'A' ? 'B' : 'A') + text.slice(1);
const B64URL = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
const flipPaddingBit = (text: string) => text.slice(0, -1) + B64URL[B64URL.indexOf(text.at(-1)!) ^ 1];

describe('confirm tokens', () => {
  it('verify to the signed address within 24 hours', async () => {
    const raw = await confirm();
    expect(await verifyToken(secret, 'confirm', raw, at(0))).toEqual({ ok: true, email: 'ada@example.com' });
    expect(await verifyToken(secret, 'confirm', raw, at(24 * 3600))).toEqual({ ok: true, email: 'ada@example.com' });
  });

  it('expire one second after 24 hours', async () => {
    expect(await verifyToken(secret, 'confirm', await confirm(), at(24 * 3600 + 1))).toEqual({ ok: false, reason: 'expired' });
  });

  it('reject an issue time more than a minute ahead', async () => {
    const raw = await confirm('ada@example.com', secret, issuedAt + 61);
    expect(await verifyToken(secret, 'confirm', raw, at(0))).toEqual({ ok: false, reason: 'invalid' });
    expect((await verifyToken(secret, 'confirm', await confirm('ada@example.com', secret, issuedAt + 60), at(0))).ok).toBe(true);
  });

  it('call a forged token invalid, never expired', async () => {
    const raw = await confirm('ada@example.com', 'other-secret');
    expect(await verifyToken(secret, 'confirm', raw, at(0))).toEqual({ ok: false, reason: 'invalid' });
    expect(await verifyToken(secret, 'confirm', raw, at(48 * 3600))).toEqual({ ok: false, reason: 'invalid' });
  });

  it('reject tampering', async () => {
    const [email, time, mac] = (await confirm()).split('.');
    const [otherEmail] = (await confirm('eve@example.com')).split('.');
    for (const raw of [
      `${otherEmail}.${time}.${mac}`,
      `${email}.${Number(time) + 1}.${mac}`,
      `${email}.0${time}.${mac}`,
      `${email}.${time}.${flipFirst(mac)}`,
      `${email}.${time}.${flipPaddingBit(mac)}`,
    ]) {
      expect(await verifyToken(secret, 'confirm', raw, at(0))).toEqual({ ok: false, reason: 'invalid' });
    }
  });

  it('do not accept an unsubscribe token', async () => {
    expect(await verifyToken(secret, 'confirm', await unsubscribe(), at(0))).toEqual({ ok: false, reason: 'invalid' });
  });

  it.each(['', '.', 'a.b', 'a.1.b.c', '!!.1.abc', 'YWRh.x1.abc', 'YWRh.1.', '_w.1.abc'])('reject the malformed token %j', async (raw) => {
    expect(await verifyToken(secret, 'confirm', raw, at(0))).toEqual({ ok: false, reason: 'invalid' });
  });
});

describe('unsubscribe tokens', () => {
  it('verify at any age and are the same for one address', async () => {
    const raw = await unsubscribe();
    expect(await unsubscribe()).toBe(raw);
    expect(await verifyToken(secret, 'unsubscribe', raw, at(365 * 24 * 3600))).toEqual({ ok: true, email: 'ada@example.com' });
  });

  it('keep a non-ASCII address intact', async () => {
    expect(await verifyToken(secret, 'unsubscribe', await unsubscribe('zoë@exämple.com'), at(0))).toEqual({ ok: true, email: 'zoë@exämple.com' });
  });

  it('reject a forged, tampered or confirm token', async () => {
    const [email, mac] = (await unsubscribe()).split('.');
    const [otherEmail] = (await unsubscribe('eve@example.com')).split('.');
    for (const raw of [await unsubscribe('ada@example.com', 'other-secret'), `${otherEmail}.${mac}`, `${email}.${flipFirst(mac)}`, `${email}.${flipPaddingBit(mac)}`, await confirm()]) {
      expect(await verifyToken(secret, 'unsubscribe', raw, at(0))).toEqual({ ok: false, reason: 'invalid' });
    }
  });
});

const optout = (email = 'ada@example.com', s = secret) => signToken(s, { purpose: 'optout', email });
const emailId = '4ef9a417-02e9-4d39-ad75-9611e0fcc33c';
const skip = (id = emailId, s = secret) => signToken(s, { purpose: 'skip', emailId: id });
const b64 = (text: string | Uint8Array) => Buffer.from(text).toString('base64url');

async function handSigned(message: string, ...fields: string[]) {
  const key = await crypto.subtle.importKey('raw', Buffer.from(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return [...fields, b64(new Uint8Array(await crypto.subtle.sign('HMAC', key, Buffer.from(message))))].join('.');
}

describe('token layout', () => {
  it('signs each purpose as base64url fields and an HMAC of its purpose line, so links already sent keep working', async () => {
    const ada = b64('ada@example.com');
    expect(await confirm()).toBe(await handSigned(`confirm\nada@example.com\n${issuedAt}`, ada, String(issuedAt)));
    expect(await unsubscribe()).toBe(await handSigned('unsubscribe\nada@example.com', ada));
    expect(await optout()).toBe(await handSigned('optout\nada@example.com', ada));
    expect(await skip()).toBe(await handSigned(`skip\n${emailId}`, b64(emailId)));
  });
});

describe('optout tokens', () => {
  it('verify at any age to the signed address', async () => {
    expect(await verifyToken(secret, 'optout', await optout(), at(365 * 24 * 3600))).toEqual({ ok: true, email: 'ada@example.com' });
    expect(await verifyToken(secret, 'optout', await optout('zoë@exämple.com'), at(0))).toEqual({ ok: true, email: 'zoë@exämple.com' });
  });

  it('reject a forged or tampered token', async () => {
    const [email, mac] = (await optout()).split('.');
    const [otherEmail] = (await optout('eve@example.com')).split('.');
    for (const raw of [await optout('ada@example.com', 'other-secret'), `${otherEmail}.${mac}`, `${email}.${flipFirst(mac)}`, `${email}.${flipPaddingBit(mac)}`]) {
      expect(await verifyToken(secret, 'optout', raw, at(0))).toEqual({ ok: false, reason: 'invalid' });
    }
  });
});

describe('skip tokens', () => {
  it('verify at any age to the scheduled email id', async () => {
    expect(await verifyToken(secret, 'skip', await skip(), at(30 * 24 * 3600))).toEqual({ ok: true, emailId });
  });

  it('reject a forged or tampered token', async () => {
    const [id, mac] = (await skip()).split('.');
    const [otherId] = (await skip('9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d')).split('.');
    for (const raw of [await skip(emailId, 'other-secret'), `${otherId}.${mac}`, `${id}.${flipFirst(mac)}`, `${id}.${flipPaddingBit(mac)}`]) {
      expect(await verifyToken(secret, 'skip', raw, at(0))).toEqual({ ok: false, reason: 'invalid' });
    }
  });
});

describe('purposes', () => {
  it('are not interchangeable, even over the same text', async () => {
    const subject = 'ada@example.com';
    const tokens = { confirm: await confirm(subject), unsubscribe: await unsubscribe(subject), optout: await optout(subject), skip: await skip(subject) };
    const purposes = Object.keys(tokens) as (keyof typeof tokens)[];
    for (const signed of purposes) {
      for (const purpose of purposes) {
        const verified = await verifyToken(secret, purpose, tokens[signed], at(0));
        expect(verified.ok, `${signed} token as ${purpose}`).toBe(signed === purpose);
      }
    }
  });
});
