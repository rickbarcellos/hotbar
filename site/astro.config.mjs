import { defineConfig, envField } from 'astro/config';
import sitemap from '@astrojs/sitemap';
import adapter from '@astrojs/vercel';
import agentVisits from './integrations/agent-visits.mjs';

const secret = () => envField.string({ context: 'server', access: 'secret', optional: true });

export default defineConfig({
  site: 'https://gethotbar.app',
  output: 'static',
  adapter: adapter(),
  trailingSlash: 'never',
  build: { inlineStylesheets: 'always' },
  integrations: [sitemap({ filter: (page) => !['/confirm', '/unsubscribe', '/skip'].includes(new URL(page).pathname) }), agentVisits()],
  env: {
    schema: {
      RESEND_API_KEY: secret(),
      RESEND_SEGMENT_ID: secret(),
      LINEAR_API_KEY: secret(),
      CONFIRM_SECRET: secret(),
      POSTAL_ADDRESS: envField.string({ context: 'server', access: 'public', optional: true }),
      HOTBAR_LAUNCHED: envField.string({ context: 'server', access: 'public', optional: true }),
    },
  },
});
