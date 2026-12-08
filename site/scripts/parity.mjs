// Screenshots the built site at the Paper boards' widths and diffs each against the board's PNG export.
// Usage: node scripts/parity.mjs <parity-dir>
//   <parity-dir>/paper/<board>.png   Paper exports at 2x (input)
//   <parity-dir>/site/<board>.png    site screenshots, composed to the board's layout (output)
//   <parity-dir>/diff/<board>.png    ImageMagick difference maps (output)
//   <parity-dir>/report.md           pixel-diff table (output)
// Needs `npm run build` (pre-launch, dist/) and `npm run build:launch` (dist-launch/) first, Google Chrome installed, and ImageMagick 7.
import { chromium } from 'playwright-core';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { serve } from './serve.mjs';

const dir = path.resolve(process.argv[2] ?? 'parity-out');
const only = process.argv[3];
const FUZZ = '8%';
const SCALE = 2;

const top = (sel, dy = 0) => ({ sel, edge: 'top', dy });
const bottom = (sel, dy = 0) => ({ sel, edge: 'bottom', dy });
const PAGE_TOP = { sel: 'body', edge: 'top', dy: 0 };
const PAGE_BOTTOM = { sel: 'body', edge: 'bottom', dy: 0 };

const flipTo = (i) => async (page) => {
  await page.locator('.stage[data-flip] [data-dot]').nth(i).click();
  await page.waitForTimeout(800);
};
const pickTide = async (page) => {
  await page.locator('label.opt', { hasText: 'Tide' }).click();
  await page.waitForTimeout(600);
};
const drumToTide = async (page) => {
  await page.locator('[data-colourways]').evaluate((el) => {
    const top = el.parentElement.getBoundingClientRect().top + scrollY - parseFloat(getComputedStyle(el).top);
    scrollTo({ top: top + 5 * el.querySelector('[data-drum] .item').offsetHeight, behavior: 'instant' });
  });
  await page.waitForTimeout(800);
  await page.locator('[data-colourways]').evaluate((el) => {
    el.style.position = 'static';
    el.parentElement.style.setProperty('--steps', '0');
  });
};

const boards = [
  { name: '1B · Hero — clean · page 1 Everyday', build: 'launch', width: 1440, segments: [[PAGE_TOP, bottom('.hero')]] },
  { name: '1B · Hero page 2 — Dev', build: 'launch', width: 1440, action: flipTo(1), segments: [[PAGE_TOP, bottom('.hero')]] },
  { name: '1B · Hero page 3 — Work', build: 'launch', width: 1440, action: flipTo(2), segments: [[PAGE_TOP, bottom('.hero')]] },
  { name: '1B · Hero page 4 — Setup', build: 'launch', width: 1440, action: flipTo(3), segments: [[PAGE_TOP, bottom('.hero')]] },
  {
    name: '1B · Hero — clean · mobile', build: 'launch', width: 390,
    segments: [[PAGE_TOP, bottom('.hero .meta')], { gap: 84, mask: true }, [bottom('.hero .meta'), bottom('.hero')]],
  },
  { name: '2 · Hero — pre-launch', build: 'pre', width: 1440, segments: [[PAGE_TOP, bottom('.hero .stage')], [top('footer'), bottom('footer')]] },
  { name: '2 · Hero — pre-launch · mobile', build: 'pre', width: 390, segments: [[PAGE_TOP, bottom('.hero .stage')], [top('footer'), bottom('footer')]] },
  { name: '3 · Features', build: 'launch', width: 1440, segments: [[top('#features'), bottom('#features')]] },
  { name: '4 · Colourways', build: 'launch', width: 1440, action: pickTide, segments: [[top('#colourways'), bottom('#colourways')]] },
  { name: '4M · Colourways — mobile drum', build: 'launch', width: 390, action: drumToTide, segments: [[top('#colourways', 16), bottom('#colourways .hint', 64)]] },
  { name: '5 · FAQ + footer', build: 'launch', width: 1440, masks: [[0, 0, 220, 70]], segments: [[top('#faq'), PAGE_BOTTOM]] },
  {
    name: '5B · FAQ — mobile (accordion)', build: 'launch', width: 390, masks: [[0, 0, 210, 62]],
    segments: [[top('#faq', 24), bottom('#faq')], [top('footer'), bottom('footer')]],
  },
  { name: '6 · Full page — desktop', build: 'launch', width: 1440, segments: [[PAGE_TOP, top('#colourways')], { action: pickTide }, [top('#colourways'), PAGE_BOTTOM]] },
  { name: '7 · Full page — mobile', build: 'launch', width: 390, segments: [[PAGE_TOP, top('#colourways')], { action: drumToTide }, [top('#colourways'), PAGE_BOTTOM]] },
];

const magick = (...args) => execFileSync('magick', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
const size = (file) => magick('identify', '-format', '%w %h', file).split(' ').map(Number);

for (const sub of ['site', 'diff', 'compare']) fs.mkdirSync(path.join(dir, sub), { recursive: true });
const servers = { pre: await serve('dist/client'), launch: await serve('dist-launch/client') };
const browser = await chromium.launch({ channel: 'chrome', headless: true });
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'parity-'));
const rows = [];

for (const board of boards.filter((b) => !only || b.name.includes(only))) {
  const paper = path.join(dir, 'paper', `${board.name}.png`);
  if (!fs.existsSync(paper)) { rows.push({ name: board.name, note: 'no Paper export' }); continue; }
  const [pw, ph] = size(paper);
  const context = await browser.newContext({ viewport: { width: board.width, height: 900 }, deviceScaleFactor: SCALE, reducedMotion: 'no-preference' });
  const page = await context.newPage();
  await page.goto(servers[board.build].url + '/', { waitUntil: 'networkidle' });
  await page.evaluate(async () => {
    document.querySelector('.stage[data-flip] .shelf')?.dispatchEvent(new WheelEvent('wheel', { deltaY: 0, bubbles: true, cancelable: true }));
    document.querySelectorAll('img[loading="lazy"]').forEach((img) => (img.loading = 'eager'));
    await Promise.all([...document.images].map((img) => img.decode().catch(() => {})));
    await document.fonts.ready;
  });
  if (board.action) await board.action(page);
  await page.waitForTimeout(300);
  const full = path.join(tmp, 'full.png');
  await page.screenshot({ path: full, fullPage: true });
  const y = (p) => page.evaluate(({ sel, edge, dy }) => {
    const r = document.querySelector(sel).getBoundingClientRect();
    return Math.round((edge === 'top' ? r.top : r.bottom) + window.scrollY + dy);
  }, p);
  const parts = [];
  const masks = [...(board.masks ?? [])];
  let cursor = 0;
  for (const [i, seg] of board.segments.entries()) {
    const part = path.join(tmp, `part${i}.png`);
    if (seg.action) {
      await seg.action(page);
      await page.waitForTimeout(300);
      await page.screenshot({ path: full, fullPage: true });
      continue;
    }
    if (seg.gap) {
      magick('-size', `${board.width * SCALE}x${seg.gap * SCALE}`, 'xc:white', part);
      if (seg.mask) masks.push([0, cursor, board.width, seg.gap]);
      cursor += seg.gap;
    } else {
      const y0 = await y(seg[0]);
      const y1 = await y(seg[1]);
      magick(full, '-crop', `${board.width * SCALE}x${(y1 - y0) * SCALE}+0+${y0 * SCALE}`, '+repage', part);
      cursor += y1 - y0;
    }
    parts.push(part);
  }
  const site = path.join(dir, 'site', `${board.name}.png`);
  magick(...parts, '-append', '-background', 'white', '-gravity', 'north', '-extent', `${pw}x${ph}`, '-alpha', 'remove', site);
  const draw = masks.map((m) => m.map((v) => v * SCALE)).flatMap(([x, yy, w, h]) => ['-draw', `rectangle ${x},${yy} ${x + w - 1},${yy + h - 1}`]);
  const a = path.join(tmp, 'a.png');
  const b = path.join(tmp, 'b.png');
  magick(paper, '-background', 'white', '-alpha', 'remove', '-fill', 'white', ...draw, a);
  magick(site, '-fill', 'white', ...draw, b);
  const diff = path.join(dir, 'diff', `${board.name}.png`);
  let ae = 0;
  try {
    ae = Number(execFileSync('magick', ['compare', '-metric', 'AE', '-fuzz', FUZZ, a, b, diff], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim().split(' ')[0]);
  } catch (e) {
    ae = Number(String(e.stderr).trim().split(' ')[0]);
  }
  magick(a, b, diff, '+append', path.join(dir, 'compare', `${board.name}.png`));
  const pct = (100 * ae) / (pw * ph);
  rows.push({ name: board.name, build: board.build, width: board.width, size: `${pw / SCALE}×${ph / SCALE}`, siteHeight: cursor, ae, pct });
  console.log(`${pct.toFixed(2).padStart(6)}%  ${board.name}  (site ${cursor}px tall, board ${ph / SCALE}px)`);
  await context.close();
}

await browser.close();
servers.pre.close();
servers.launch.close();
fs.rmSync(tmp, { recursive: true, force: true });
const md = [
  `# Visual parity at ${SCALE}x, fuzz ${FUZZ}`,
  '',
  '| Board | Build | Width | Board size | Site height | Differing pixels |',
  '|---|---|---|---|---|---|',
  ...rows.map((r) => r.note ? `| ${r.name} | | | | | ${r.note} |` : `| ${r.name} | ${r.build} | ${r.width} | ${r.size} | ${r.siteHeight} | ${r.pct.toFixed(2)}% (${r.ae}) |`),
];
if (!only) fs.writeFileSync(path.join(dir, 'report.md'), md.join('\n') + '\n');
