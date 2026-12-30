import { experimental_AstroContainer as AstroContainer } from 'astro/container';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { agentRoutes } from '../integrations/agent-visits.mjs';

const OFFICIAL: Record<string, string[]> = {
  dock: ['support.apple.com'],
  spotlight: ['support.apple.com'],
  cooldock: ['cooldock.app'],
  launchos: ['launchosapp.com'],
  raycast: ['www.raycast.com', 'manual.raycast.com'],
};

const render = async (launched: string) => {
  vi.resetModules();
  vi.stubEnv('HOTBAR_LAUNCHED', launched);
  const [{ default: Compare }, { GET }] = await Promise.all([import('../src/pages/compare.astro'), import('../src/pages/llms.txt')]);
  const html = await (await AstroContainer.create()).renderToString(Compare, { request: new Request('https://gethotbar.app/compare') });
  return { html, llms: await (await GET({} as Parameters<typeof GET>[0])).text() };
};

const text = (html: string) => html.replace(/<(script|style)[\s\S]*?<\/\1>/g, '').replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ');
const hosts = (html: string) => [...html.matchAll(/<a\b[^>]*href="(https:[^"]*)"/g)].map((m) => new URL(m[1]).host);

describe('compare page', () => {
  let page: Awaited<ReturnType<typeof render>>;
  beforeEach(async () => {
    page = await render('1');
  });
  afterEach(() => vi.unstubAllEnvs());

  it('says who made it, when it was checked and who should skip Hotbar', () => {
    const body = text(page.html);
    expect(body).toContain('We make Hotbar for Mac');
    expect(body).toMatch(/Last checked \w+ \d{1,2}, 20\d\d/);
    expect(body).toMatch(/Skip it if your Mac has an Intel processor or runs macOS 15 or earlier/);
  });

  it('names the topic in its title and heading, and says what Hotbar is', () => {
    expect(page.html).toMatch(/<title>[^<]*Mac app launchers[^<]*Hotbar[^<]*<\/title>/);
    expect(text(page.html.match(/<h1[\s\S]*?<\/h1>/)?.[0] ?? '')).toContain('Mac app launchers');
    const lead = page.html.match(/<p class="lead"[\s\S]*?<\/p>/)?.[0] ?? '';
    expect(text(lead)).toContain('Hotbar is a free app launcher');
    expect(lead).toMatch(/<a href="\/"[^>]*>Hotbar for Mac<\/a>/);
  });

  it.each(Object.entries(OFFICIAL))('sources every claim about %s from its own site', (id, allowed) => {
    const section = page.html.match(new RegExp(`<section id="${id}"[\\s\\S]*?</section>`))?.[0] ?? '';
    expect(hosts(section).length).toBeGreaterThan(0);
    for (const host of hosts(section)) expect(allowed).toContain(host);
  });

  it('keeps to what we may say about Hotbar', () => {
    const body = text(page.html);
    expect(body).not.toMatch(/launchpad (replacement|alternative)|bring(s)? (back )?launchpad|collects nothing|never goes online|\bbest\b|\bfastest\b/i);
    expect(page.html).not.toMatch(/<img\b/);
  });

  it('gets the same head and opt-out as the other pages', () => {
    expect(page.html).toContain('<link rel="canonical" href="https://gethotbar.app/compare">');
    expect(page.html).toContain('content="https://gethotbar.app/og/compare.png"');
    expect(page.html).toContain('hotbar:notrack');
    expect(agentRoutes.every((route) => new RegExp(route.src).test('/compare'))).toBe(true);
  });

  it('is linked from the footer and llms.txt, next to a link to llms.txt', () => {
    const footer = page.html.match(/<footer[\s\S]*<\/footer>/)?.[0] ?? '';
    expect(footer).toContain('href="/compare"');
    expect(footer).toContain('href="/llms.txt"');
    expect(page.html.match(/<header[\s\S]*?<\/header>/)?.[0]).not.toMatch(/\/compare|llms\.txt/);
    expect(page.llms).toContain('- [Compare](https://gethotbar.app/compare):');
  });

  it('has no GitHub link or download before launch', async () => {
    expect((await render('')).html).not.toMatch(/github\.com|Hotbar\.dmg/i);
  });
});
