/// <reference types="vitest/config" />
import { getViteConfig } from 'astro/config';

export default getViteConfig({ test: { server: { deps: { inline: ['@vercel/analytics', '@vercel/speed-insights'] } } } });
