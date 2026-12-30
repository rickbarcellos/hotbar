// Runs Lighthouse (headless Google Chrome) on the built pages, mobile and desktop.
// Usage: npm run build && npm run build:launch && node scripts/lighthouse.mjs [out-dir]
// serve.mjs compresses text with brotli, as the production CDN does.
import lighthouse from 'lighthouse';
import * as chromeLauncher from 'chrome-launcher';
import fs from 'node:fs';
import path from 'node:path';
import { serve } from './serve.mjs';

const dir = path.resolve(process.argv[2] ?? 'lighthouse-out');
fs.mkdirSync(dir, { recursive: true });
const builds = { 'pre-launch': 'dist/client', launch: 'dist-launch/client' };
const pages = ['/', '/compare', '/privacy'];
const categories = ['performance', 'accessibility', 'best-practices', 'seo'];
const chrome = await chromeLauncher.launch({ chromeFlags: ['--headless=new', '--no-first-run', '--no-default-browser-check'] });
const rows = [];

for (const [build, out] of Object.entries(builds)) {
  const server = await serve(out);
  for (const page of pages) {
    for (const formFactor of ['mobile', 'desktop']) {
      const config = formFactor === 'desktop'
        ? (await import('lighthouse/core/config/desktop-config.js')).default
        : undefined;
      const result = await lighthouse(server.url + page, { port: chrome.port, output: 'html', onlyCategories: categories, logLevel: 'error' }, config);
      const name = `${build}${page === '/' ? '-home' : page.replaceAll('/', '-')}-${formFactor}`;
      fs.writeFileSync(path.join(dir, `${name}.html`), result.report);
      const scores = Object.fromEntries(categories.map((c) => [c, Math.round(result.lhr.categories[c].score * 100)]));
      const failing = Object.values(result.lhr.audits)
        .filter((a) => a.score !== null && a.score < 0.9 && a.scoreDisplayMode !== 'informative' && a.scoreDisplayMode !== 'manual' && a.scoreDisplayMode !== 'notApplicable')
        .map((a) => a.id);
      rows.push({ build, page, formFactor, ...scores, failing });
      console.log(`${name.padEnd(32)} perf ${scores.performance}  a11y ${scores.accessibility}  bp ${scores['best-practices']}  seo ${scores.seo}${failing.length ? '  below 90: ' + failing.join(', ') : ''}`);
    }
  }
  server.close();
}

chrome.kill();
fs.writeFileSync(path.join(dir, 'summary.json'), JSON.stringify(rows, null, 2) + '\n');
const low = rows.filter((r) => r.performance < 95 || r.accessibility < 95 || r.seo < 95);
process.exitCode = low.length ? 1 : 0;
