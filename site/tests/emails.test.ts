import { afterEach, describe, expect, it, vi } from 'vitest';

const DMG = 'https://updates.gethotbar.app/Hotbar.dmg';
const BREW = 'brew install --cask gethotbar/tap/hotbar';
const requires = 'Requires an Apple silicon Mac with macOS 26 or later.';
const reason = 'Sent once, because you asked at gethotbar.app.';
const copyright = '© 2026 Hotbar';

const attr = (html: string, tag: string, name: string) =>
  [...html.matchAll(new RegExp(`<${tag}\\b[^>]*\\s${name}\\s*=\\s*(["'])(.*?)\\1`, 'gi'))].map((m) => m[2]);

afterEach(() => vi.unstubAllEnvs());

describe.each([{ brew: undefined }, { brew: '1' }])('download link with HOTBAR_BREW=$brew', ({ brew }) => {
  async function render() {
    vi.resetModules();
    vi.stubEnv('HOTBAR_BREW', brew);
    const { downloadLinkEmail } = await import('../src/lib/emails');
    return downloadLinkEmail();
  }

  it('shows only the requested installation instructions and one-time delivery reason', async () => {
    const { subject, html } = await render();
    expect(subject).toBe('Your Hotbar download link');
    expect(html).toMatch(/^<!doctype html>/);
    expect(html).toContain(`<title>${subject}</title>`);
    const copy = html
      .replace(/^[\s\S]*?<body[^>]*>/, '')
      .replace(/<!--[\s\S]*?-->/g, '')
      .replace(/<[^>]*>|&#847;|&zwnj;|&nbsp;/g, ' ')
      .replace(/\s+/g, ' ')
      .trim();
    expect(copy).toBe(
      `Open this on your Mac to install. hotbar Open this on your Mac. Download for Mac ${brew ? `Or with Homebrew $ ${BREW} ` : ''}${requires} ${reason} ${copyright}`,
    );
  });

  it('links only to the DMG in standard and Outlook buttons and loads only the hosted logo', async () => {
    const { html } = await render();
    expect(attr(html, 'a', 'href')).toEqual([DMG]);
    expect(attr(html, 'v:roundrect', 'href')).toEqual([DMG]);
    expect(html).toContain('>Download for Mac</a>');
    expect(html).toContain('>Download for Mac</center>');
    expect(attr(html, 'img', 'src')).toEqual(['https://gethotbar.app/email/logo@2x.png']);
    expect(attr(html, 'img', 'alt')).toEqual(['Hotbar']);
  });

  it('includes the same instructions and only the DMG link in plain text', async () => {
    const { text } = await render();
    expect(text).toBe(
      `Open this on your Mac.\n\nDownload for Mac: ${DMG}\n\n${brew ? `Or with Homebrew:\n${BREW}\n\n` : ''}${requires}\n\n--\n${reason}\n${copyright}\n`,
    );
  });
});
