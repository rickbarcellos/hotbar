import { experimental_AstroContainer as AstroContainer } from 'astro/container';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import vm from 'node:vm';
import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import Analytics from '../src/components/Analytics.astro';
import middleware, { AGENTS } from '../src/lib/agents.mjs';
import { addAgentVisits, agentRoutes } from '../integrations/agent-visits.mjs';

const CHROME = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36';

describe('?notrack opt-out', () => {
  let script = '';
  beforeAll(async () => {
    const html = await (await AstroContainer.create()).renderToString(Analytics);
    script = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]).find((s) => s.includes('hotbar:notrack')) ?? '';
  });

  const visit = (search: string, store: Map<string, string>, userAgent = CHROME) => {
    const window: Record<string, unknown> = {};
    const localStorage = {
      getItem: (k: string) => store.get(k) ?? null,
      setItem: (k: string, v: string) => void store.set(k, v),
      removeItem: (k: string) => void store.delete(k),
    };
    vm.runInNewContext(script, { window, location: { search }, navigator: { userAgent }, localStorage, URLSearchParams });
    return window;
  };
  const dropped = (window: Record<string, unknown>) => {
    const hooks = [window.webAnalyticsBeforeSend, window.speedInsightsBeforeSend];
    if (hooks.every((hook) => hook === undefined)) return false;
    return hooks.every((hook) => typeof hook === 'function' && hook({ type: 'pageview', url: 'https://gethotbar.app/' }) === null);
  };

  it('runs before the analytics scripts and leaves normal visitors untouched', () => {
    expect(script).toBeTruthy();
    expect(dropped(visit('', new Map()))).toBe(false);
  });

  it('drops every event from the visit that sets ?notrack=1 and from later visits', () => {
    const store = new Map<string, string>();
    expect(dropped(visit('?notrack=1', store))).toBe(true);
    expect(store.get('hotbar:notrack')).toBe('1');
    expect(dropped(visit('', store))).toBe(true);
    expect(dropped(visit('?utm_source=x', store))).toBe(true);
  });

  it('counts again after ?notrack=0', () => {
    const store = new Map([['hotbar:notrack', '1']]);
    expect(dropped(visit('?notrack=0', store))).toBe(false);
    expect(store.has('hotbar:notrack')).toBe(false);
    expect(dropped(visit('', store))).toBe(false);
  });

  it('still drops the ?notrack=1 visit when storage is blocked', () => {
    const window: Record<string, unknown> = {};
    const blocked = { getItem: () => { throw new Error('blocked'); }, setItem: () => { throw new Error('blocked'); }, removeItem: () => {} };
    vm.runInNewContext(script, { window, location: { search: '?notrack=1' }, navigator: { userAgent: CHROME }, localStorage: blocked, URLSearchParams });
    expect(dropped(window)).toBe(true);
  });

  it.each(AGENTS)('drops pageviews from a browser that identifies as %s', (agent) => {
    expect(dropped(visit('', new Map(), `${CHROME} (compatible; ${agent}/1.0)`))).toBe(true);
  });
});

describe('agent visits', () => {
  afterEach(() => vi.restoreAllMocks());

  const request = (path: string, headers: Record<string, string>) => new Request(`https://gethotbar.app${path}`, { headers });

  it.each([
    ['ChatGPT-User', 'Mozilla/5.0 AppleWebKit/537.36 (KHTML, like Gecko); compatible; ChatGPT-User/1.0; +https://openai.com/bot', '/privacy'],
    ['Claude-User', 'Claude-User/1.0 (+Claude-User@anthropic.com)', '/'],
    ['PerplexityBot', 'Mozilla/5.0 AppleWebKit/537.36 (KHTML, like Gecko; compatible; PerplexityBot/1.0; +https://perplexity.ai/perplexitybot)', '/llms.txt'],
  ])('logs %s with the path and lets the request through', async (agent, ua, path) => {
    const log = vi.spyOn(console, 'log').mockImplementation(() => {});
    const res = middleware(request(path, { 'user-agent': ua }));
    expect(log).toHaveBeenCalledWith(JSON.stringify({ event: 'agent_visit', agent, path }));
    expect(res.headers.get('x-middleware-next')).toBe('1');
    expect(await res.text()).toBe('');
  });

  it('labels a Web Bot Auth request by its Signature-Agent', () => {
    const log = vi.spyOn(console, 'log').mockImplementation(() => {});
    middleware(request('/', { 'user-agent': CHROME, 'signature-agent': '"https://chatgpt.com"' }));
    expect(log).toHaveBeenCalledWith(JSON.stringify({ event: 'agent_visit', agent: 'signed:chatgpt.com', path: '/' }));
  });

  it('logs nothing for a browser', () => {
    const log = vi.spyOn(console, 'log').mockImplementation(() => {});
    expect(middleware(request('/', { 'user-agent': CHROME })).headers.get('x-middleware-next')).toBe('1');
    expect(log).not.toHaveBeenCalled();
  });

  it('runs the middleware only for named or signed agents, never for assets or analytics', () => {
    const [named, signed] = agentRoutes;
    const matches = (value: string, ua: string) => new RegExp(`^${value}$`).test(ua);
    const { value: ua } = named.has[0] as { value: string };
    expect(matches(ua, 'curl/8.7.1 ChatGPT-User/1.0')).toBe(true);
    expect(matches(ua, 'Claude-User/1.0')).toBe(true);
    expect(matches(ua, CHROME)).toBe(false);
    expect(signed.has[0]).toEqual({ type: 'header', key: 'signature-agent' });
    expect(signed.missing).toEqual([named.has[0]]);
    for (const route of agentRoutes) {
      const src = new RegExp(route.src);
      expect(['/', '/privacy', '/llms.txt', '/robots.txt'].every((p) => src.test(p))).toBe(true);
      expect(['/_astro/index.css', '/_vercel/insights/view'].some((p) => src.test(p))).toBe(false);
    }
  });

  it('adds the middleware ahead of every other route and ships agents.mjs as its edge function', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'agent-visits-'));
    try {
      const output = pathToFileURL(`${dir}/`);
      const existing = [{ src: '^/(.*)/$', headers: { Location: '/$1' }, status: 308 }, { handle: 'filesystem' }];
      await writeFile(join(dir, 'config.json'), JSON.stringify({ version: 3, routes: existing }));
      await addAgentVisits(output);
      await addAgentVisits(output);
      const config = JSON.parse(await readFile(join(dir, 'config.json'), 'utf8'));
      expect(config.routes).toEqual([...agentRoutes, ...existing]);
      const fn = join(dir, 'functions/_agent-visits.func');
      expect(JSON.parse(await readFile(join(fn, '.vc-config.json'), 'utf8'))).toEqual({ runtime: 'edge', entrypoint: 'index.mjs' });
      expect(await readFile(join(fn, 'index.mjs'), 'utf8')).toBe(await readFile(new URL('../src/lib/agents.mjs', import.meta.url), 'utf8'));
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  });
});
