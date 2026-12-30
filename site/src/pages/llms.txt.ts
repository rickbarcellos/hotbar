import type { APIRoute } from 'astro';
import { faq } from '../data/site';
import { BREW_COMMAND, DESCRIPTION, DOWNLOAD_URL, LAUNCHED, SITE_URL } from '../config';

export const GET: APIRoute = () => {
  const install = LAUNCHED
    ? `- Install: download it from ${DOWNLOAD_URL}${BREW_COMMAND ? `, or run \`${BREW_COMMAND}\`` : ''}.`
    : '- Status: Downloads are coming soon to this site.';
  const body = [
    '# Hotbar for Mac',
    '',
    `> ${DESCRIPTION} Free, open source (MIT), macOS 26+ on Apple silicon.`,
    '',
    'Key facts:',
    '- Native macOS app (Swift, AppKit, Core Animation). No web views.',
    '- One Dock icon opens a dark shelf of app icons. Pages hold up to 24 apps; scroll or swipe on the shelf to flip pages. Each page has a title, an optional shortcut and its own colorway.',
    '- File Tray: holds one file or a whole pile while you switch folders, then you drag out copies. The originals stay where they were.',
    '- Eight colorways: Original, Ivory, Ink, Graphite, Frost, Tide, Fern, Ember.',
    '- Privacy: no tracking, no analytics, no identifiers, no crash uploads. The app goes online in two cases only: update checks the user asks for or turns on, and feedback the user writes in the in-app form and sends.',
    install,
    '- Not to be confused with "hotbar" in video games.',
    '',
    '## FAQ',
    ...faq.map((item) => `- ${item.schemaQ} ${item.schemaA ?? item.a.replaceAll('`', '')}`),
    '',
    '## Pages',
    `- [Home](${SITE_URL}/): what Hotbar does, features, colorways, FAQ`,
    `- [Compare](${SITE_URL}/compare): Hotbar next to the Dock, Spotlight, CoolDock, LaunchOS and Raycast, with sources and when to pick each`,
    `- [Privacy](${SITE_URL}/privacy): what the app and this site send, and when`,
    '',
  ].join('\n');
  return new Response(body, { headers: { 'content-type': 'text/plain; charset=utf-8' } });
};
