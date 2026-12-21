import { BREW_COMMAND, DOWNLOAD_URL, SITE_URL } from '../config';

export type Rendered = { subject: string; html: string; text: string };

const ASSETS = `${SITE_URL}/email`;
const SANS = "Geist, -apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif";
const MONO = "'Geist Mono', ui-monospace, SFMono-Regular, Menlo, Consolas, monospace";
const LIGHT = { bg: '#FFFFFF', text: '#161616', secondary: '#6E6E73', hairline: '#E5E5EA', code: '#F5F5F7' };
const DARK = { bg: '#141414', text: '#F5F5F7', secondary: '#A1A1A6', hairline: '#2A2A2A', code: '#1D1D1D' };

const SUBJECT = 'Your Hotbar download link';
const HEADING = 'Open this on your Mac.';
const DOWNLOAD_LABEL = 'Download for Mac';
const BREW_LABEL = 'Or with Homebrew';
const REQUIRES = 'Requires an Apple silicon Mac with macOS 26 or later.';
const REASON = 'Sent once, because you asked at gethotbar.app.';
const COPYRIGHT = '© 2026 Hotbar';

const esc = (s: string) =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');

const row = (html: string, after: number) => `<tr><td align="center" style="padding:0 0 ${after}px">${html}</td></tr>`;

const dark = {
  text: `.t{color:${DARK.text}!important}.s{color:${DARK.secondary}!important}.btl{color:#161616!important}`,
  background: `.bg{background-color:${DARK.bg}!important}.cb{background-color:${DARK.code}!important}.btn{background-color:${DARK.text}!important}.hl{border-top-color:${DARK.hairline}!important}`,
};

const scoped = (prefix: string, css: string) => css.replace(/(^|})([^{}]+)\{/g, `$1${prefix} $2{`);

const style = [
  `@font-face{font-family:Geist;font-style:normal;font-weight:100 900;src:url(${ASSETS}/geist.woff2) format('woff2')}`,
  `@font-face{font-family:'Geist Mono';font-style:normal;font-weight:100 900;src:url(${ASSETS}/geist-mono.woff2) format('woff2')}`,
  ':root{color-scheme:light dark;supported-color-schemes:light dark}',
  '@media (max-width:599px){.content{padding:32px 24px 40px!important}.h1{font-size:28px!important;line-height:34px!important}.code{width:100%!important}}',
  `@media (prefers-color-scheme:dark){${dark.text}${dark.background}}`,
  scoped('[data-ogsc]', dark.text),
  scoped('[data-ogsb]', dark.background),
].join('\n');

const header = row(
  '<table role="presentation" align="center" cellpadding="0" cellspacing="0" border="0"><tr>' +
    `<td valign="middle" style="padding:0 8px 0 0;vertical-align:middle"><img src="${ASSETS}/logo@2x.png" width="28" height="28" alt="Hotbar" style="display:block;width:28px;height:28px;border:0"></td>` +
    `<td class="t" valign="middle" style="padding:0 0 2px;vertical-align:middle;font-family:${SANS};font-size:22px;line-height:24px;font-weight:650;letter-spacing:-0.055em;color:${LIGHT.text}">hotbar</td>` +
    '</tr></table>',
  44,
);

const heading = row(
  `<h1 class="t h1" style="margin:0 auto;max-width:460px;text-wrap:balance;font-family:${SANS};font-size:30px;line-height:36px;font-weight:700;letter-spacing:-0.025em;color:${LIGHT.text}">${esc(HEADING)}</h1>`,
  24,
);

const buttonUrl = esc(DOWNLOAD_URL);
const buttonWidth = DOWNLOAD_LABEL.length * 9 + 52;
const button = row(
  `<table role="presentation" align="center" cellpadding="0" cellspacing="0" border="0"><tr><td class="btn" align="center" bgcolor="${LIGHT.text}" style="border-radius:999px;background-color:${LIGHT.text}">` +
    `<!--[if mso]><v:roundrect xmlns:v="urn:schemas-microsoft-com:vml" xmlns:w="urn:schemas-microsoft-com:office:word" href="${buttonUrl}" style="height:48px;v-text-anchor:middle;width:${buttonWidth}px" arcsize="50%" stroke="f" fillcolor="${LIGHT.text}"><w:anchorlock/><center style="color:#FFFFFF;font-family:Helvetica,Arial,sans-serif;font-size:16px;font-weight:600">${esc(DOWNLOAD_LABEL)}</center></v:roundrect><![endif]-->` +
    `<!--[if !mso]><!--><a class="btn btl" href="${buttonUrl}" style="display:inline-block;padding:14px 26px;border-radius:999px;background-color:${LIGHT.text};font-family:${SANS};font-size:16px;line-height:20px;font-weight:600;color:#FFFFFF;text-decoration:none">${esc(DOWNLOAD_LABEL)}</a><!--<![endif]-->` +
    '</td></tr></table>',
  32,
);

function homebrew(command: string) {
  const font = `font-family:${MONO};font-size:14px;line-height:20px`;
  return [
    row(
      `<p class="s" style="margin:0 auto;max-width:460px;text-wrap:balance;font-family:${MONO};font-size:12px;line-height:16px;letter-spacing:0.06em;text-transform:uppercase;color:${LIGHT.secondary}">${esc(BREW_LABEL)}</p>`,
      10,
    ),
    row(
      `<table role="presentation" class="code cb" align="center" cellpadding="0" cellspacing="0" border="0" bgcolor="${LIGHT.code}" style="border-radius:12px;background-color:${LIGHT.code}"><tr>` +
        `<td class="s" valign="top" style="padding:14px 0 14px 16px;vertical-align:top;${font};color:${LIGHT.secondary}">$</td>` +
        `<td class="t" align="left" style="padding:14px 16px 14px 10px;text-align:left;${font};color:${LIGHT.text}">${esc(command)}</td>` +
        '</tr></table>',
      20,
    ),
  ];
}

const requirements = row(
  `<p class="s" style="margin:0 auto;max-width:460px;text-wrap:balance;font-family:${SANS};font-size:15px;line-height:22px;color:${LIGHT.secondary}">${esc(REQUIRES)}</p>`,
  0,
);

const footerStyle = `margin:0;font-family:${SANS};font-size:13px;line-height:20px;color:${LIGHT.secondary}`;
const footer =
  `<tr><td style="padding:48px 0 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>` +
  `<td class="hl" align="center" style="padding:24px 0 0;border-top:1px solid ${LIGHT.hairline}">` +
  `<p class="s" style="${footerStyle}">${esc(REASON)}</p>` +
  `<p class="s" style="${footerStyle};margin-top:4px">${COPYRIGHT}</p>` +
  '</td></tr></table></td></tr>';

export function downloadLinkEmail(): Rendered {
  const body = [header, heading, button, ...(BREW_COMMAND ? homebrew(BREW_COMMAND) : []), requirements, footer];
  return {
    subject: SUBJECT,
    html: `<!doctype html>
<html lang="en" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="x-apple-disable-message-reformatting">
<meta name="color-scheme" content="light dark">
<meta name="supported-color-schemes" content="light dark">
<title>${esc(SUBJECT)}</title>
<!--[if mso]><noscript><xml><o:OfficeDocumentSettings><o:PixelsPerInch>96</o:PixelsPerInch></o:OfficeDocumentSettings></xml></noscript><![endif]-->
<style>
${style}
</style>
</head>
<body class="bg" style="margin:0;padding:0;background-color:${LIGHT.bg}">
<div style="display:none;max-height:0;overflow:hidden;mso-hide:all">Open this on your Mac to install.${'&#847;&zwnj;&nbsp;'.repeat(60)}</div>
<table role="presentation" class="bg" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="${LIGHT.bg}" style="background-color:${LIGHT.bg}"><tr><td align="center">
<table role="presentation" width="600" cellpadding="0" cellspacing="0" border="0" style="width:100%;max-width:600px"><tr><td class="content" align="center" style="padding:48px 40px 40px;text-align:center">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
${body.join('\n')}
</table>
</td></tr></table>
</td></tr></table>
</body>
</html>
`,
    text: `${HEADING}\n\n${DOWNLOAD_LABEL}: ${DOWNLOAD_URL}\n\n${BREW_COMMAND ? `${BREW_LABEL}:\n${BREW_COMMAND}\n\n` : ''}${REQUIRES}\n\n--\n${REASON}\n${COPYRIGHT}\n`,
  };
}
