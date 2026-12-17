import { BREW_COMMAND, DOWNLOAD_URL, REPO_URL, SITE_URL, X_URL } from '../config';

export type Rendered = { subject: string; html: string; text: string };

const ASSETS = `${SITE_URL}/email`;
const SANS = "Geist, -apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif";
const MONO = "'Geist Mono', ui-monospace, SFMono-Regular, Menlo, Consolas, monospace";
const LIGHT = { bg: '#FFFFFF', text: '#161616', secondary: '#6E6E73', hairline: '#E5E5EA', code: '#F5F5F7' };
const DARK = { bg: '#141414', text: '#F5F5F7', secondary: '#A1A1A6', hairline: '#2A2A2A', code: '#1D1D1D' };
const LINES = { 17: 26, 15: 22 } as const;
const SIGNED_UP = 'You signed up at gethotbar.app.';
const COPYRIGHT = '© 2026 Richard Barcellos';
const ON_X = `Hotbar on X: ${X_URL}`;

const esc = (s: string) =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');

const row = (html: string, after: number) => `<tr><td align="center" style="padding:0 0 ${after}px">${html}</td></tr>`;

const dark = {
  text: `.t,.fl{color:${DARK.text}!important}.s{color:${DARK.secondary}!important}.btl{color:#161616!important}`,
  background: `.bg{background-color:${DARK.bg}!important}.cb{background-color:${DARK.code}!important}.btn{background-color:${DARK.text}!important}.hl{border-top-color:${DARK.hairline}!important}`,
};

const scoped = (prefix: string, css: string) => css.replace(/(^|})([^{}]+)\{/g, (_, close, sel: string) => `${close}${sel.split(',').map((s) => `${prefix} ${s}`).join(',')}{`);

const style = [
  `@font-face{font-family:Geist;font-style:normal;font-weight:100 900;src:url(${ASSETS}/geist.woff2) format('woff2')}`,
  `@font-face{font-family:'Geist Mono';font-style:normal;font-weight:100 900;src:url(${ASSETS}/geist-mono.woff2) format('woff2')}`,
  ':root{color-scheme:light dark;supported-color-schemes:light dark}',
  '@media (max-width:599px){.content{padding:32px 24px 40px!important}.h1{font-size:28px!important;line-height:34px!important}.code{width:100%!important}}',
  `@media (prefers-color-scheme:dark){${dark.text}${dark.background}}`,
  scoped('[data-ogsc]', dark.text),
  scoped('[data-ogsb]', dark.background),
].join('\n');

function heading(text: string, after: number) {
  return row(
    `<h1 class="t h1" style="margin:0 auto;max-width:460px;text-wrap:balance;font-family:${SANS};font-size:30px;line-height:36px;font-weight:700;letter-spacing:-0.025em;color:${LIGHT.text}">${esc(text)}</h1>`,
    after,
  );
}

function text(copy: string, { tone = 'secondary', size = 17, after = 0 }: { tone?: 'primary' | 'secondary'; size?: 17 | 15; after?: number } = {}) {
  const [cls, colour] = tone === 'primary' ? ['t', LIGHT.text] : ['s', LIGHT.secondary];
  return row(
    `<p class="${cls}" style="margin:0 auto;max-width:460px;text-wrap:balance;font-family:${SANS};font-size:${size}px;line-height:${LINES[size]}px;color:${colour}">${esc(copy)}</p>`,
    after,
  );
}

function button(label: string, href: string, after: number) {
  const url = esc(href);
  const width = label.length * 9 + 52;
  return row(
    `<table role="presentation" align="center" cellpadding="0" cellspacing="0" border="0"><tr><td class="btn" align="center" bgcolor="${LIGHT.text}" style="border-radius:999px;background-color:${LIGHT.text}">` +
      `<!--[if mso]><v:roundrect xmlns:v="urn:schemas-microsoft-com:vml" xmlns:w="urn:schemas-microsoft-com:office:word" href="${url}" style="height:48px;v-text-anchor:middle;width:${width}px" arcsize="50%" stroke="f" fillcolor="${LIGHT.text}"><w:anchorlock/><center style="color:#FFFFFF;font-family:Helvetica,Arial,sans-serif;font-size:16px;font-weight:600">${esc(label)}</center></v:roundrect><![endif]-->` +
      `<!--[if !mso]><!--><a class="btn btl" href="${url}" style="display:inline-block;padding:14px 26px;border-radius:999px;background-color:${LIGHT.text};font-family:${SANS};font-size:16px;line-height:20px;font-weight:600;color:#FFFFFF;text-decoration:none">${esc(label)}</a><!--<![endif]-->` +
      '</td></tr></table>',
    after,
  );
}

function image(file: string, width: number, height: number, alt: string, after: number) {
  return row(
    `<img src="${ASSETS}/${file}" width="${width}" height="${height}" alt="${esc(alt)}" style="display:block;margin:0 auto;width:100%;max-width:${width}px;height:auto;border:0">`,
    after,
  );
}

function label(copy: string, after: number) {
  return row(
    `<p class="s" style="margin:0 auto;max-width:460px;text-wrap:balance;font-family:${MONO};font-size:12px;line-height:16px;letter-spacing:0.06em;text-transform:uppercase;color:${LIGHT.secondary}">${esc(copy)}</p>`,
    after,
  );
}

function code(command: string, after: number) {
  const font = `font-family:${MONO};font-size:14px;line-height:20px`;
  return row(
    `<table role="presentation" class="code cb" align="center" cellpadding="0" cellspacing="0" border="0" bgcolor="${LIGHT.code}" style="border-radius:12px;background-color:${LIGHT.code}"><tr>` +
      `<td class="s" valign="top" style="padding:14px 0 14px 16px;vertical-align:top;${font};color:${LIGHT.secondary}">$</td>` +
      `<td class="t" align="left" style="padding:14px 16px 14px 10px;text-align:left;${font};color:${LIGHT.text}">${esc(command)}</td>` +
      '</tr></table>',
    after,
  );
}

const lines = (s: string) => esc(s).replace(/\n/g, '<br>');

function footer({ reason, link, address }: { reason: string; link?: { label: string; href: string }; address?: string }) {
  const line = `margin:0;font-family:${SANS};font-size:13px;line-height:20px;color:${LIGHT.secondary}`;
  const anchor = link
    ? ` <a class="fl" href="${esc(link.href)}" style="color:${LIGHT.text};text-decoration:underline">${esc(link.label)}</a>`
    : '';
  return {
    html:
      `<tr><td style="padding:48px 0 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>` +
      `<td class="hl" align="center" style="padding:24px 0 0;border-top:1px solid ${LIGHT.hairline}">` +
      `<p style="margin:0 0 12px"><a href="${X_URL}" style="display:inline-block;text-decoration:none"><img src="${ASSETS}/x@2x.png" width="16" height="16" alt="Hotbar on X" style="display:block;width:16px;height:16px;border:0"></a></p>` +
      `<p class="s" style="${line}">${lines(reason)}${anchor}</p>` +
      `<p class="s" style="${line};margin-top:4px">${COPYRIGHT}${address ? `<br>${lines(address)}` : ''}</p>` +
      '</td></tr></table></td></tr>',
    text: `--\n${ON_X}\n${reason}${link ? ` ${link.label}: ${link.href}` : ''}\n${COPYRIGHT}\n${address ? `${address}\n` : ''}`,
  };
}

const header = row(
  '<table role="presentation" align="center" cellpadding="0" cellspacing="0" border="0"><tr>' +
    `<td valign="middle" style="padding:0 8px 0 0;vertical-align:middle"><img src="${ASSETS}/logo@2x.png" width="28" height="28" alt="Hotbar" style="display:block;width:28px;height:28px;border:0"></td>` +
    `<td class="t" valign="middle" style="padding:0 0 2px;vertical-align:middle;font-family:${SANS};font-size:22px;line-height:24px;font-weight:650;letter-spacing:-0.055em;color:${LIGHT.text}">hotbar</td>` +
    '</tr></table>',
  44,
);

function layout(subject: string, preheader: string, body: string[], foot: string) {
  return `<!doctype html>
<html lang="en" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="x-apple-disable-message-reformatting">
<meta name="color-scheme" content="light dark">
<meta name="supported-color-schemes" content="light dark">
<title>${esc(subject)}</title>
<!--[if mso]><noscript><xml><o:OfficeDocumentSettings><o:PixelsPerInch>96</o:PixelsPerInch></o:OfficeDocumentSettings></xml></noscript><![endif]-->
<style>
${style}
</style>
</head>
<body class="bg" style="margin:0;padding:0;background-color:${LIGHT.bg}">
<div style="display:none;max-height:0;overflow:hidden;mso-hide:all">${esc(preheader)}${'&#847;&zwnj;&nbsp;'.repeat(60)}</div>
<table role="presentation" class="bg" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="${LIGHT.bg}" style="background-color:${LIGHT.bg}"><tr><td align="center">
<table role="presentation" width="600" cellpadding="0" cellspacing="0" border="0" style="width:100%;max-width:600px"><tr><td class="content" align="center" style="padding:48px 40px 40px;text-align:center">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
${[header, ...body, foot].join('\n')}
</table>
</td></tr></table>
</td></tr></table>
</body>
</html>
`;
}


export function confirmEmail(urls: { confirm: string; unsubscribe: string }): Rendered {
  const subject = 'Confirm your email';
  const foot = footer({ reason: SIGNED_UP, link: { label: 'Unsubscribe', href: urls.unsubscribe } });
  return {
    subject,
    html: layout(
      subject,
      'One tap to join the Hotbar list.',
      [heading('Confirm your email', 12), text('One tap and you’re on the list.', { after: 32 }), button('Confirm email', urls.confirm, 0)],
      foot.html,
    ),
    text: `Confirm your email\n\nOne tap and you’re on the list:\n${urls.confirm}\n\n${foot.text}`,
  };
}

export function onTheListEmail(unsubscribe: string): Rendered {
  const subject = 'You’re on the list';
  const foot = footer({ reason: SIGNED_UP, link: { label: 'Unsubscribe', href: unsubscribe } });
  return {
    subject,
    html: layout(
      subject,
      'One Dock icon. Pages of apps, a scroll apart.',
      [
        heading('You’re on the list.', 12),
        text('One Dock icon. Pages of apps, a scroll apart.', { after: 32 }),
        image('shelf@2x.png', 520, 340, 'The Hotbar shelf: app icons on a dark panel above the Dock.', 32),
        text('We’ll email once, when it ships.', { tone: 'primary' }),
      ],
      foot.html,
    ),
    text: `You’re on the list.\n\nOne Dock icon. Pages of apps, a scroll apart.\n\nWe’ll email once, when it ships.\n\n${foot.text}`,
  };
}

export function downloadLinkEmail(skip?: string): Rendered {
  const subject = 'Your Hotbar download link';
  const requires = 'Requires an Apple silicon Mac with macOS 26 or later.';
  const foot = footer(
    skip
      ? { reason: 'You asked at gethotbar.app.\nRick follows up once, in two days.', link: { label: 'Skip it', href: skip } }
      : { reason: 'Sent once, because you asked at gethotbar.app.' },
  );
  return {
    subject,
    html: layout(
      subject,
      'Open this on your Mac to install.',
      [
        heading('Open this on your Mac.', 24),
        button('Download for Mac', DOWNLOAD_URL, 32),
        ...(BREW_COMMAND ? [label('Or with Homebrew', 10), code(BREW_COMMAND, 20)] : []),
        text(requires, { size: 15 }),
      ],
      foot.html,
    ),
    text: `Open this on your Mac.\n\nDownload for Mac: ${DOWNLOAD_URL}\n\n${BREW_COMMAND ? `Or with Homebrew:\n${BREW_COMMAND}\n\n` : ''}${requires}\n\n${foot.text}`,
  };
}

export function followUpEmail({ unsubscribe, address }: { unsubscribe: string; address: string }): Rendered {
  const subject = 'How’s Hotbar working for you?';
  const ask = 'You asked for the download link two days ago. If you’ve had a chance to try it, I’d love to hear what you think. Just hit reply. It comes straight to me.';
  const foot = footer({ reason: 'You asked for the link at gethotbar.app.', link: { label: 'Unsubscribe', href: unsubscribe }, address });
  return {
    subject,
    html: layout(
      subject,
      'Just hit reply. It comes straight to me.',
      [
        heading('How’s Hotbar working for you?', 12),
        text(ask, { after: 20 }),
        text('And if it’s earned its spot in your Dock, a star on GitHub helps other people find it.', { after: 32 }),
        button('Star on GitHub', REPO_URL, 28),
        text('— Rick', { tone: 'primary' }),
      ],
      foot.html,
    ),
    text: `How’s Hotbar working for you?\n\n${ask}\n\nAnd if it’s earned its spot in your Dock, a star on GitHub helps other people find it:\n${REPO_URL}\n\n— Rick\n\n${foot.text}`,
  };
}
