import { experimental_AstroContainer as AstroContainer } from 'astro/container';
import { afterEach, describe, expect, it, vi } from 'vitest';

const DMG = 'https://updates.gethotbar.app/Hotbar.dmg';
const BREW = 'brew install --cask rickbarcellos/tap/hotbar';

const site = async ({ launched = '', brew = '' }) => {
  vi.resetModules();
  vi.stubEnv('HOTBAR_LAUNCHED', launched);
  vi.stubEnv('HOTBAR_BREW', brew);
  const [{ default: Home }, { GET }, { downloadLinkEmail }] = await Promise.all([
    import('../src/pages/index.astro'),
    import('../src/pages/llms.txt'),
    import('../src/lib/emails'),
  ]);
  const container = await AstroContainer.create();
  const home = await container.renderToString(Home);
  const email = downloadLinkEmail();
  return {
    home,
    text: home.replace(/<[^>]*>/g, ''),
    llms: await (await GET({} as Parameters<typeof GET>[0])).text(),
    email: `${email.html}\n${email.text}`,
    links: [...home.matchAll(/<a\b[^>]*href="([^"]*)"[^>]*>([\s\S]*?)<\/a>/g)].map((m) => ({ href: m[1], text: m[2].replace(/<[^>]*>/g, '').trim() })),
    app: [...home.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)]
      .map((m) => JSON.parse(m[1]))
      .find((s) => s['@type'] === 'SoftwareApplication'),
  };
};

const mentionsBrew = /brew install|homebrew|rickbarcellos\/tap/i;

afterEach(() => vi.unstubAllEnvs());

describe('launch links', () => {
  it('sends every Download to the DMG and keeps the Changelog on GitHub releases', async () => {
    const { links, app, llms, email } = await site({ launched: '1' });
    const downloads = links.filter((l) => l.text.startsWith('Download'));
    expect(downloads.map((l) => l.text)).toEqual(['Download', 'Download', 'Download for Mac', 'Download for Mac']);
    expect(new Set(downloads.map((l) => l.href))).toEqual(new Set([DMG]));
    expect(links.find((l) => l.text === 'Changelog')?.href).toBe('https://github.com/rickbarcellos/hotbar/releases');
    expect(app.downloadUrl).toBe(DMG);
    expect(llms).toContain(`- Install: download it from ${DMG}.`);
    expect(email).toContain(`href="${DMG}"`);
    expect(email).toContain(`Download for Mac: ${DMG}`);
    for (const page of [links.map((l) => l.href).join('\n'), JSON.stringify(app), llms, email]) expect(page).not.toContain('releases/latest');
  });

  it('leaves Homebrew out of the launch site and the download email without HOTBAR_BREW', async () => {
    const { home, text, llms, email } = await site({ launched: '1' });
    for (const page of [home, llms, email]) expect(page).not.toMatch(mentionsBrew);
    expect(text).toContain('Download it, open the disk image and drag Hotbar to Applications.');
    expect(home).toContain('Download it from gethotbar.app, open the disk image and drag Hotbar to Applications.');
  });

  it('adds the Homebrew command everywhere with HOTBAR_BREW=1', async () => {
    const { home, text, links, llms, email } = await site({ launched: '1', brew: '1' });
    expect(home).toContain(`data-copy="${BREW}"`);
    expect(text).toContain(`Download it, or run ${BREW}.`);
    expect(home).toContain(`Download it from gethotbar.app, or run ${BREW}.`);
    expect(llms).toContain(`- Install: download it from ${DMG}, or run \`${BREW}\`.`);
    expect(email).toContain('Or with Homebrew');
    expect(email).toContain(`Or with Homebrew:\n${BREW}`);
    expect(new Set(links.filter((l) => l.text.startsWith('Download')).map((l) => l.href))).toEqual(new Set([DMG]));
  });

  it.each([{ brew: '' }, { brew: '1' }])('shows no download or Homebrew before launch (HOTBAR_BREW=$brew)', async ({ brew }) => {
    const { home, llms, app } = await site({ brew });
    for (const page of [home, llms]) {
      expect(page).not.toMatch(mentionsBrew);
      expect(page).not.toContain(DMG);
      expect(page).not.toContain('/releases');
    }
    expect(app.downloadUrl).toBeUndefined();
  });
});
