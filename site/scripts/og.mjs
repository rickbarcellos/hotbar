// Renders the Open Graph images and app icons from the built site's own markup and CSS.
// Usage: npm run build && node scripts/og.mjs   (writes public/og/*.png and public/*.png; rebuild afterwards)
import { chromium } from 'playwright-core';
import fs from 'node:fs';
import { serve } from './serve.mjs';

const server = await serve('dist/client');
const browser = await chromium.launch({ channel: 'chrome', headless: true });
fs.mkdirSync('public/og', { recursive: true });

async function card(name, build) {
  const page = await browser.newPage({ viewport: { width: 1440, height: 1000 }, deviceScaleFactor: 1, reducedMotion: 'reduce' });
  await page.goto(server.url + '/', { waitUntil: 'networkidle' });
  await page.evaluate(async () => {
    document.querySelectorAll('img[loading="lazy"]').forEach((img) => (img.loading = 'eager'));
    await Promise.all([...document.images].map((img) => img.decode().catch(() => {})));
    await document.fonts.ready;
  });
  await page.evaluate(build);
  await page.waitForTimeout(200);
  await page.screenshot({ path: `public/og/${name}.png`, clip: { x: 0, y: 0, width: 1200, height: 630 } });
  await page.close();
}

const frame = () => {
  const el = document.createElement('div');
  el.style.cssText = 'position:fixed;inset:0 auto auto 0;width:1200px;height:630px;z-index:99;background:#fff;overflow:hidden;font-family:var(--font-brand)';
  document.body.append(el);
  return el;
};

await card('home', `(${frame})(); (() => {
  const el = document.body.lastElementChild;
  const stage = document.querySelector('.stage[data-flip]').cloneNode(true);
  stage.querySelector('.pointer')?.remove();
  stage.style.cssText = 'position:absolute;left:640px;top:96px;width:1060px;height:720px;zoom:0.68;border-radius:44px';
  const lockup = document.querySelector('header .lockup').cloneNode(true);
  lockup.style.cssText = 'position:absolute;left:51.2px;top:56px;zoom:1.25';
  const h = document.createElement('p');
  h.textContent = 'Every app, one flip away.';
  h.style.cssText = 'position:absolute;left:64px;top:196px;width:340px;font-size:64px;font-weight:650;letter-spacing:-0.045em;line-height:66px;color:#161616';
  const sub = document.createElement('p');
  sub.textContent = 'Hotbar for Mac';
  sub.style.cssText = 'position:absolute;left:64px;bottom:64px;font-size:22px;font-weight:500;color:#6e6e73;letter-spacing:-0.01em';
  el.append(stage, lockup, h, sub);
})()`);

const titleCard = (name, title, line) => card(name, `(${frame})(); (() => {
  const el = document.body.lastElementChild;
  const wash = document.querySelector('.stage[data-flip]').cloneNode(false);
  wash.style.cssText = 'position:absolute;left:0;right:0;bottom:0;height:64px;width:1200px;border-radius:0;border:0;padding:0';
  const lockup = document.querySelector('header .lockup').cloneNode(true);
  lockup.style.cssText = 'position:absolute;left:51.4px;top:64px;zoom:1.4';
  const h = document.createElement('p');
  h.textContent = '${title}';
  h.style.cssText = 'position:absolute;left:72px;top:230px;font-size:128px;font-weight:650;letter-spacing:-0.05em;line-height:128px;color:#161616';
  const sub = document.createElement('p');
  sub.textContent = '${line}';
  sub.style.cssText = 'position:absolute;left:72px;top:384px;font-size:30px;color:#4a4a4f;letter-spacing:-0.01em';
  el.append(wash, lockup, h, sub);
})()`);

await titleCard('privacy', 'Privacy', 'No tracking, analytics or identifiers.');
await titleCard('compare', 'Compare', 'Hotbar next to the Dock, Spotlight and others.');

const svg = fs.readFileSync('public/favicon.svg', 'utf8');
async function icon(file, size, square = false) {
  const page = await browser.newPage({ viewport: { width: size, height: size }, deviceScaleFactor: 1 });
  const markup = square ? svg.replace('rx="22.4" ', '') : svg;
  await page.setContent(`<style>html,body{margin:0;background:transparent}svg{display:block;width:${size}px;height:${size}px}</style>${markup}`);
  await page.screenshot({ path: file, omitBackground: true, clip: { x: 0, y: 0, width: size, height: size } });
  await page.close();
}
await icon('public/icon-512.png', 512);
await icon('public/favicon-32.png', 32);
await icon('public/apple-touch-icon.png', 180, true);

await browser.close();
server.close();
console.log('Wrote public/og/home.png, public/og/privacy.png, public/og/compare.png, public/icon-512.png, public/favicon-32.png, public/apple-touch-icon.png');
