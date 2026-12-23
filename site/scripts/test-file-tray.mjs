import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { chromium } from 'playwright-core';

const [dir] = process.argv.slice(2);
assert(dir, 'Usage: node scripts/test-file-tray.mjs <client dir>');
const html = readFileSync(join(dir, 'index.html'), 'utf8');
assert.equal(html.match(/<script [^>]*src=/g)?.length, 1, 'Keep the demo in the homepage bundle, not in a request ahead of the launcher');

const browser = await chromium.launch({ channel: 'chrome', headless: true });
const errors = [];
try {
  for (const width of [1440, 390, 320]) {
    const mobile = width < 720;
    const page = await browser.newPage({
      viewport: { width, height: mobile ? 844 : 900 }, isMobile: mobile, hasTouch: mobile,
      reducedMotion: mobile ? 'reduce' : 'no-preference',
    });
    page.on('pageerror', (error) => errors.push(error.message));
    page.on('filechooser', () => errors.push('Unexpected file prompt'));
    await page.route('**/*', (route) => {
      const request = route.request();
      const { origin, pathname } = new URL(request.url());
      if (origin === 'https://build.invalid' && request.method() === 'GET') {
        if (pathname === '/') return route.fulfill({ contentType: 'text/html', body: html });
        if (pathname.startsWith('/_vercel/')) return route.fulfill({ contentType: 'application/javascript', body: '' });
        if (/^\/(_astro\/|icons\/|favicon)/.test(pathname)) return route.fulfill({ path: join(dir, pathname) });
      }
      errors.push(`Unexpected ${request.method()} request`);
      return route.abort();
    });
    await page.goto('https://build.invalid/');
    const tray = page.locator('#tray');
    assert.equal(await tray.count(), 1);
    assert.equal(await page.locator('main > .hero + #features + #tray + .track + #faq').count(), 1);
    const shelf = page.locator('[data-flip] .shelf');
    await shelf.press('ArrowRight');
    assert.equal(await shelf.locator('.title').textContent(), 'Dev');
    assert.equal(await tray.getAttribute('data-phase'), null);

    const next = tray.locator('#advance');
    const step = async (label) => {
      assert.equal((await next.textContent()).trim(), label);
      if (mobile) await next.tap();
      else await next.press('Enter');
      assert.equal(await tray.evaluate((el) => el.getAnimations({ subtree: true }).length), 0);
    };
    if (await page.locator('#features .gh').isVisible()) {
      await page.keyboard.press('Tab');
      assert(await page.locator('#features .gh').evaluate((link) => link.matches(':focus-visible')));
    }
    await page.keyboard.press('Tab');
    assert(await next.evaluate((button) => button.matches(':focus-visible')));
    await tray.evaluate((el) => el.scrollIntoView({ block: 'center', behavior: 'instant' }));
    await step('Park Cover.png');
    assert(await tray.locator('#row').isVisible());
    await step('Open Deliverables');
    assert(await tray.locator('#card').isVisible());
    assert(await tray.locator('.mini-shelf').isHidden());
    await step('Copy here');
    assert(await tray.locator('#card').isHidden());
    assert.equal(await tray.locator('#folder-name').textContent(), 'Deliverables');
    assert(await tray.locator('#file').isVisible());
    await step('View original');
    assert.equal(await tray.locator('#folder-name').textContent(), 'Artwork');
    assert(await tray.locator('#file').isVisible());
    await step('Replay');
    if (!mobile) {
      const sample = tray.locator('#sample');
      await sample.dragTo(tray.locator('.mini-shelf .apps'));
      assert(await tray.locator('#row').isVisible(), 'A file let go anywhere on the shelf goes in the tray');
      await tray.locator('#clear').click();
      await sample.dragTo(tray.locator('#well'));
      await tray.getByRole('button', { name: 'Deliverables', exact: true }).click();
      await sample.dragTo(tray.locator('#empty'));
      assert.match(await tray.getByRole('status').textContent(), /Copied to Deliverables/);
    }
    await page.close();
  }
  assert.deepEqual(errors, []);
} finally {
  await browser.close();
}
