// Renders the signup emails to HTML, text and screenshots at 600 and 390 px, light and dark.
// Usage: node scripts/emails.mjs [out-dir]   (default emails-out/; images and fonts load from public/email)
import { chromium } from 'playwright-core';
import { createServer } from 'vite';
import fs from 'node:fs';
import path from 'node:path';

const out = process.argv[2] ?? 'emails-out';
const vite = await createServer({ configFile: false, logLevel: 'error', appType: 'custom', server: { middlewareMode: true, hmr: false } });
const { confirmEmail, onTheListEmail, downloadLinkEmail, followUpEmail } = await vite.ssrLoadModule('/src/lib/emails.ts');
await vite.close();

const unsubscribe = 'https://gethotbar.app/unsubscribe#YWRhQGV4YW1wbGUuY29t.c2FtcGxlLXNpZ25hdHVyZQ';
const emails = {
  '01-confirm': confirmEmail({ confirm: 'https://gethotbar.app/confirm#YWRhQGV4YW1wbGUuY29t.1765238400.c2FtcGxlLXNpZ25hdHVyZQ', unsubscribe }),
  '02-on-the-list': onTheListEmail(unsubscribe),
  '03-download-link': downloadLinkEmail(),
  '03-download-link-skip': downloadLinkEmail('https://gethotbar.app/skip#NGVmOWE0MTctMDJlOS00ZDM5LWFkNzUtOTYxMWUwZmNjMzNj.c2FtcGxlLXNpZ25hdHVyZQ'),
  '06-follow-up': followUpEmail({ unsubscribe: 'https://gethotbar.app/unsubscribe#YWRhQGV4YW1wbGUuY29t.b3B0b3V0LXNpZ25hdHVyZQ', address: '[Mailing address, City, ST ZIP]' }),
};

fs.mkdirSync(out, { recursive: true });
const browser = await chromium.launch({ channel: 'chrome', headless: true });
const types = { '.png': 'image/png', '.woff2': 'font/woff2' };

for (const [name, email] of Object.entries(emails)) {
  fs.writeFileSync(path.join(out, `${name}.html`), email.html);
  fs.writeFileSync(path.join(out, `${name}.txt`), email.text);
  for (const width of [600, 390]) {
    for (const colorScheme of ['light', 'dark']) {
      const page = await browser.newPage({ viewport: { width, height: 100 }, deviceScaleFactor: 2, colorScheme });
      await page.route('https://gethotbar.app/email/*', (route) => {
        const file = path.join('public/email', path.basename(new URL(route.request().url()).pathname));
        if (!fs.existsSync(file)) return route.fulfill({ status: 404 });
        return route.fulfill({ body: fs.readFileSync(file), contentType: types[path.extname(file)], headers: { 'access-control-allow-origin': '*' } });
      });
      await page.route(/^(?!https:\/\/gethotbar\.app\/email\/)https?:/, (route) => route.abort());
      await page.setContent(email.html, { waitUntil: 'networkidle' });
      await page.evaluate(async () => {
        await Promise.all([...document.images].map((img) => img.decode()));
        await document.fonts.ready;
        const missing = [...document.fonts].filter((f) => f.status === 'error').map((f) => f.family);
        if (missing.length) throw new Error(`Fonts failed: ${missing.join(', ')}`);
      });
      const file = path.join(out, `${name}-${width}-${colorScheme}.png`);
      await page.screenshot({ path: file, fullPage: true });
      console.log(file);
      await page.close();
    }
  }
}

await browser.close();
