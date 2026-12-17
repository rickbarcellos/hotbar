import { afterEach, expect, it, vi } from 'vitest';

const questions = async (launched: string) => {
  vi.resetModules();
  vi.stubEnv('HOTBAR_LAUNCHED', launched);
  const { faq } = await import('../src/data/site');
  return faq.map((item) => item.q);
};

afterEach(() => vi.unstubAllEnvs());

it('holds the install answer until launch', async () => {
  expect(await questions('')).not.toContain('How do I install it?');
  expect(await questions('1')).toContain('How do I install it?');
});
