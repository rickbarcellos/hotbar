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
