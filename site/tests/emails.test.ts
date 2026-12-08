import { describe, expect, it } from 'vitest';
import { confirmEmail, downloadLinkEmail, onTheListEmail } from '../src/lib/emails';
import { BREW_COMMAND, DOWNLOAD_URL, X_URL } from '../src/config';

const confirm = 'https://gethotbar.app/confirm#abc.123.def';
const unsubscribe = 'https://gethotbar.app/unsubscribe#abc.def';

const emails = [
  { name: '01 confirm', email: confirmEmail({ confirm, unsubscribe }), hrefs: [confirm, unsubscribe, X_URL] },
  { name: '02 on the list', email: onTheListEmail(unsubscribe), hrefs: [unsubscribe, X_URL] },
  { name: '03 download link', email: downloadLinkEmail(), hrefs: [DOWNLOAD_URL, X_URL] },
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

  it('03 gives the download and Homebrew command, sent once with no unsubscribe', () => {
    const { subject, html, text } = downloadLinkEmail();
    expect(subject).toBe('Your Hotbar download link');
    expect(html).toContain(BREW_COMMAND);
    expect(html).toContain('Sent once, because you asked at gethotbar.app.');
    expect(html).not.toContain('Unsubscribe');
    expect(text).toBe(
      `Open this on your Mac.\n\nDownload for Mac: ${DOWNLOAD_URL}\n\nOr with Homebrew:\n${BREW_COMMAND}\n\nRequires an Apple silicon Mac with macOS 26 or later.\n\n--\nHotbar on X: https://x.com/gethotbar\nSent once, because you asked at gethotbar.app.\n© 2026 Richard Barcellos\n`,
    );
  });

  it('escapes interpolated URLs', () => {
    const { html } = confirmEmail({ confirm: 'https://gethotbar.app/confirm#"><script>', unsubscribe });
    expect(html).not.toContain('"><script>');
    expect(html).toContain('&quot;&gt;&lt;script&gt;');
  });
});
