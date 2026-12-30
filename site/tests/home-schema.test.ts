import { experimental_AstroContainer as AstroContainer } from 'astro/container';
import { expect, it } from 'vitest';
import Home from '../src/pages/index.astro';
import { GET } from '../src/pages/llms.txt';

it('tells search engines the site name, with fallbacks for a name others use too', async () => {
  const html = await (await AstroContainer.create()).renderToString(Home);
  const schema = [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)].map((m) => JSON.parse(m[1]));
  const site = schema.find((s) => s['@type'] === 'WebSite');
  expect(site).toMatchObject({ name: 'Hotbar', url: 'https://gethotbar.app/' });
  expect(site.alternateName).toContain('Hotbar for Mac');
  expect(html).toContain(`<meta property="og:site_name" content="${site.name}">`);
});

it('describes the File Tray wherever machines read about Hotbar', async () => {
  const html = await (await AstroContainer.create()).renderToString(Home);
  const app = [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)].map((m) => JSON.parse(m[1])).find((s) => s['@type'] === 'SoftwareApplication');
  expect(app.featureList.join('\n')).toContain('File Tray');
  expect(await (await GET({} as Parameters<typeof GET>[0])).text()).toContain('File Tray');
});
