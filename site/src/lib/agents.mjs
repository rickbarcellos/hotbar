export const AGENTS = [
  'ChatGPT-User',
  'OAI-SearchBot',
  'GPTBot',
  'Claude-User',
  'ClaudeBot',
  'Claude-SearchBot',
  'Perplexity-User',
  'PerplexityBot',
  'Bytespider',
];

export function agentOf(headers) {
  const ua = headers.get('user-agent') ?? '';
  const named = AGENTS.find((agent) => ua.includes(agent));
  if (named) return named;
  const signer = headers.get('signature-agent')?.match(/https?:\/\/([^/"\s,;]+)/)?.[1];
  return signer ? `signed:${signer}` : undefined;
}

export default function middleware(request) {
  const agent = agentOf(request.headers);
  if (agent) console.log(JSON.stringify({ event: 'agent_visit', agent, path: new URL(request.url).pathname }));
  return new Response(null, { headers: { 'x-middleware-next': '1' } });
}
