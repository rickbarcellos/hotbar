import { vi } from 'vitest';

export type Call = { url: string; method: string; headers: Record<string, string>; body: any };
type Route = (call: Call) => Response | Promise<Response> | undefined;

export const reply = (status: number, body: unknown = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

export function mockFetch(...routes: Route[]) {
  const calls: Call[] = [];
  const fn = vi.fn(async (input: string | URL | Request, init: RequestInit = {}) => {
    const raw = typeof init.body === 'string' ? init.body : '';
    const call: Call = {
      url: String(input),
      method: init.method ?? 'GET',
      headers: Object.fromEntries(new Headers(init.headers).entries()),
      body: raw ? JSON.parse(raw) : undefined,
    };
    calls.push(call);
    for (const route of routes) {
      const res = await route(call);
      if (res) return res;
    }
    throw new Error(`Unexpected fetch: ${call.method} ${call.url}`);
  });
  vi.stubGlobal('fetch', fn);
  return calls;
}

export const post = (url: string, body: unknown, headers: Record<string, string> = {}) =>
  new Request(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...headers },
    body: typeof body === 'string' ? body : JSON.stringify(body),
  });
