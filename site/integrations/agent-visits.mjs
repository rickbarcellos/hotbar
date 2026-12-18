import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';
import { AGENTS } from '../src/lib/agents.mjs';

const FUNCTION = '_agent-visits';
const PATHS = '^/(?!_astro/|_vercel/).*$';
const NAMED = { type: 'header', key: 'user-agent', value: `.*(?:${AGENTS.join('|')}).*` };

export const agentRoutes = [
  { src: PATHS, has: [NAMED], middlewarePath: FUNCTION, continue: true },
  { src: PATHS, has: [{ type: 'header', key: 'signature-agent' }], missing: [NAMED], middlewarePath: FUNCTION, continue: true },
];

export async function addAgentVisits(output) {
  const configFile = new URL('config.json', output);
  const config = JSON.parse(await readFile(configFile, 'utf8'));
  config.routes = [...agentRoutes, ...config.routes.filter((route) => route.middlewarePath !== FUNCTION)];
  await writeFile(configFile, JSON.stringify(config, null, '\t'));
  const folder = new URL(`functions/${FUNCTION}.func/`, output);
  await mkdir(folder, { recursive: true });
  await copyFile(new URL('../src/lib/agents.mjs', import.meta.url), new URL('index.mjs', folder));
  await writeFile(new URL('.vc-config.json', folder), JSON.stringify({ runtime: 'edge', entrypoint: 'index.mjs' }));
}

export default function agentVisits() {
  let root;
  return {
    name: 'hotbar:agent-visits',
    hooks: {
      'astro:config:done': ({ config }) => {
        root = config.root;
      },
      'astro:build:done': () => addAgentVisits(new URL('.vercel/output/', root)),
    },
  };
}
