# Site analytics

gethotbar.app counts visits with Vercel Web Analytics and page speed with Speed Insights. Both run in the visitor's browser. Requests that don't run JavaScript, like curl, aren't counted. Vercel's script also ignores automated browsers (`navigator.webdriver` or a `Headless` user agent).

## Stop counting your own browser

Open any page with `?notrack=1`, for example https://gethotbar.app/?notrack=1. That browser stores `hotbar:notrack` in localStorage and sends no Web Analytics or Speed Insights events from then on, starting with that visit.

- Do it once in each browser and profile on each device. Private windows forget it when they close.
- To count that browser again, open any page with `?notrack=0`.
- To check: in the browser console, `localStorage.getItem('hotbar:notrack')` returns `"1"` while the browser is opted out.

Browsers whose user agent names a known AI agent (the list below) send no events either, so they never count as human visits.

## See AI agent visits

A small edge middleware logs every request from a self-identified AI agent. It runs only when the user agent names one of the agents in [`site/src/lib/agents.mjs`](../site/src/lib/agents.mjs), or when the request carries a Web Bot Auth `Signature-Agent` header. Paths under `/_astro/` and `/_vercel/` are skipped. The CDN checks that condition before the middleware runs, so ordinary visits never invoke it. In production, Vercel serves the analytics endpoints from hashed paths instead of `/_vercel/`, and those requests aren't logged either.

Agents: ChatGPT-User, OAI-SearchBot, GPTBot, Claude-User, ClaudeBot, Claude-SearchBot, Perplexity-User, PerplexityBot and Bytespider. Google-Extended and Applebot-Extended are robots.txt tokens, not user agents, so no request carries them. Google and Apple crawl as Googlebot and Applebot.

Each visit is one log line:

```json
{"event":"agent_visit","agent":"ChatGPT-User","path":"/privacy"}
```

A signed request without a known user agent is labeled by its signer, for example `"agent":"signed:chatgpt.com"`. Neither the user agent nor the signature is verified, so treat these lines as what the client claims.

To see them, open the `hotbar` project in Vercel, choose **Logs**, and search for `agent_visit`. Add an agent name, such as `ClaudeBot`, or a path to narrow the search. The Hobby plan keeps runtime logs for 1 hour.

For a longer view, **Observability › CDN Requests** breaks traffic down by bot, including AI crawlers, on every plan. It lists only bots Vercel verified, so a curl with a borrowed user agent doesn't show there.

To try it, send a request and then search the logs:

```sh
curl -s -o /dev/null -A 'ChatGPT-User/1.0' https://gethotbar.app/privacy
```

## Cloudflare

gethotbar.app's DNS is on Cloudflare, but the site's records are DNS-only, not proxied. Cloudflare doesn't see site traffic, so its AI crawler analytics stay empty for the site. updates.gethotbar.app is proxied, because a Cloudflare Worker serves it.
