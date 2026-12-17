import { afterEach, describe, expect, it, vi } from 'vitest';
import { confirmEmail, downloadLinkEmail, followUpEmail, onTheListEmail } from '../src/lib/emails';
import { DOWNLOAD_URL, REPO_URL, X_URL } from '../src/config';

const confirm = 'https://gethotbar.app/confirm#abc.123.def';
const unsubscribe = 'https://gethotbar.app/unsubscribe#abc.def';
const skip = 'https://gethotbar.app/skip#ghi.jkl';
const optout = 'https://gethotbar.app/unsubscribe#mno.pqr';
const address = '1 Infinite Loop, Cupertino, CA 95014';

const emails = [
  { name: '01 confirm', email: confirmEmail({ confirm, unsubscribe }), hrefs: [confirm, unsubscribe, X_URL] },
  { name: '02 on the list', email: onTheListEmail(unsubscribe), hrefs: [unsubscribe, X_URL] },
  { name: '03 download link', email: downloadLinkEmail(), hrefs: [DOWNLOAD_URL, X_URL] },
  { name: '03 download link with a follow-up', email: downloadLinkEmail(skip), hrefs: [DOWNLOAD_URL, skip, X_URL] },
  { name: '06 follow-up', email: followUpEmail({ unsubscribe: optout, address }), hrefs: [REPO_URL, optout, X_URL] },
];

const attr = (html: string, tag: string, name: string) =>
  [...html.matchAll(new RegExp(`<${tag}\\b[^>]*\\s${name}="([^"]*)"`, 'g'))].map((m) => m[1].replace(/&amp;/g, '&'));

describe('emails', () => {
  it.each(emails)('$name has a subject, HTML and plain text', ({ email }) => {
    expect(email.subject).toBeTruthy();
    expect(email.html).toMatch(/^<!doctype html>/);
    expect(email.html).toContain(`<title>${email.subject}</title>`);
    expect(email.text.trim()).toBeTruthy();
  });

  it.each(emails)('$name links only where it should', ({ email, hrefs }) => {
    expect(new Set([...attr(email.html, 'a', 'href'), ...attr(email.html, 'v:roundrect', 'href')])).toEqual(new Set(hrefs));
    for (const href of hrefs) expect(email.text).toContain(href);
  });

  it.each(emails)('$name shows only the hosted logo, shelf and X images', ({ email }) => {
    for (const src of attr(email.html, 'img', 'src')) {
      expect(['https://gethotbar.app/email/logo@2x.png', 'https://gethotbar.app/email/shelf@2x.png', 'https://gethotbar.app/email/x@2x.png']).toContain(src);
    }
    expect(attr(email.html, 'img', 'src')).toContain('https://gethotbar.app/email/logo@2x.png');
    expect(email.html).toContain('alt="Hotbar on X"');
  });

  it.each(emails)('$name carries the footer without the address placeholder', ({ email }) => {
    for (const body of [email.html, email.text]) {
      expect(body).toContain('© 2026 Richard Barcellos');
      expect(body).not.toContain('[Mailing address');
    }
    expect(`${email.subject}\n${email.text}`).not.toContain("'");
  });

  it('01 asks to confirm with one button and an unsubscribe link', () => {
    const { subject, html, text } = confirmEmail({ confirm, unsubscribe });
    expect(subject).toBe('Confirm your email');
    expect(html).toContain('One tap to join the Hotbar list.');
    expect(html).toContain('>Confirm email</a>');
    expect(text).toBe(
      `Confirm your email\n\nOne tap and you’re on the list:\n${confirm}\n\n--\nHotbar on X: https://x.com/gethotbar\nYou signed up at gethotbar.app. Unsubscribe: ${unsubscribe}\n© 2026 Richard Barcellos\n`,
    );
  });

  it('02 shows the shelf and says it emails once', () => {
    const { subject, html, text } = onTheListEmail(unsubscribe);
    expect(subject).toBe('You’re on the list');
    expect(html).toContain('One Dock icon. Pages of apps, a scroll apart.');
    expect(html).not.toContain('Nothing else');
    expect(html).toContain('alt="The Hotbar shelf: app icons on a dark panel above the Dock."');
    expect(text).toBe(
      `You’re on the list.\n\nOne Dock icon. Pages of apps, a scroll apart.\n\nWe’ll email once, when it ships.\n\n--\nHotbar on X: https://x.com/gethotbar\nYou signed up at gethotbar.app. Unsubscribe: ${unsubscribe}\n© 2026 Richard Barcellos\n`,
    );
  });

  it('03 gives the download link without Homebrew, sent once with no unsubscribe', () => {
    const { subject, html, text } = downloadLinkEmail();
    expect(subject).toBe('Your Hotbar download link');
    expect(html).not.toMatch(/brew/i);
    expect(html).toContain('Sent once, because you asked at gethotbar.app.');
    expect(html).not.toContain('Unsubscribe');
    expect(text).toBe(
      `Open this on your Mac.\n\nDownload for Mac: ${DOWNLOAD_URL}\n\nRequires an Apple silicon Mac with macOS 26 or later.\n\n--\nHotbar on X: https://x.com/gethotbar\nSent once, because you asked at gethotbar.app.\n© 2026 Richard Barcellos\n`,
    );
  });

  describe('with HOTBAR_BREW=1', () => {
    const brew = 'brew install --cask rickbarcellos/tap/hotbar';
    const load = async () => {
      vi.resetModules();
      vi.stubEnv('HOTBAR_BREW', '1');
      return import('../src/lib/emails');
    };
    afterEach(() => vi.unstubAllEnvs());

    it('03 adds the Homebrew command under the download link', async () => {
      const { html, text } = (await load()).downloadLinkEmail();
      expect(html).toContain('Or with Homebrew');
      expect(html).toContain(brew);
      expect(text).toBe(
        `Open this on your Mac.\n\nDownload for Mac: ${DOWNLOAD_URL}\n\nOr with Homebrew:\n${brew}\n\nRequires an Apple silicon Mac with macOS 26 or later.\n\n--\nHotbar on X: https://x.com/gethotbar\nSent once, because you asked at gethotbar.app.\n© 2026 Richard Barcellos\n`,
      );
    });
  });

  it('03 with a follow-up says Rick follows up once and links to skip it', () => {
    const { subject, html, text } = downloadLinkEmail(skip);
    expect(subject).toBe('Your Hotbar download link');
    expect(html).toContain(`You asked at gethotbar.app.<br>Rick follows up once, in two days. <a class="fl" href="${skip}"`);
    expect(html).toContain('>Skip it</a>');
    expect(html).not.toContain('Sent once');
    expect(text).toBe(
      `Open this on your Mac.\n\nDownload for Mac: ${DOWNLOAD_URL}\n\nRequires an Apple silicon Mac with macOS 26 or later.\n\n--\nHotbar on X: https://x.com/gethotbar\nYou asked at gethotbar.app.\nRick follows up once, in two days. Skip it: ${skip}\n© 2026 Richard Barcellos\n`,
    );
  });

  it('06 asks for a reply and a star, signed by Rick, with an unsubscribe link and the postal address', () => {
    const { subject, html, text } = followUpEmail({ unsubscribe: optout, address });
    expect(subject).toBe('How’s Hotbar working for you?');
    expect(html).toContain('Just hit reply. It comes straight to me.&#847;');
    expect(html).toContain('>Star on GitHub</a>');
    expect(html).toContain('>\u2014 Rick</p>');
    expect(html).toContain(`You asked for the link at gethotbar.app. <a class="fl" href="${optout}"`);
    expect(html).toContain(`© 2026 Richard Barcellos<br>${address}</p>`);
    expect(text).toBe(
      `How’s Hotbar working for you?\n\nYou asked for the download link two days ago. If you’ve had a chance to try it, I’d love to hear what you think. Just hit reply. It comes straight to me.\n\nAnd if it’s earned its spot in your Dock, a star on GitHub helps other people find it:\nhttps://github.com/rickbarcellos/hotbar\n\n\u2014 Rick\n\n--\nHotbar on X: https://x.com/gethotbar\nYou asked for the link at gethotbar.app. Unsubscribe: ${optout}\n© 2026 Richard Barcellos\n${address}\n`,
    );
  });

  it('06 escapes the postal address', () => {
    const { html } = followUpEmail({ unsubscribe: optout, address: '<b>1 Main St</b>' });
    expect(html).not.toContain('<b>1 Main St</b>');
    expect(html).toContain('&lt;b&gt;1 Main St&lt;/b&gt;');
  });

  it('escapes interpolated URLs', () => {
    const { html } = confirmEmail({ confirm: 'https://gethotbar.app/confirm#"><script>', unsubscribe });
    expect(html).not.toContain('"><script>');
    expect(html).toContain('&quot;&gt;&lt;script&gt;');
  });
});
