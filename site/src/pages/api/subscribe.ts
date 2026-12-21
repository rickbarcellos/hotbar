import type { APIRoute } from 'astro';
import { HOTBAR_LAUNCHED, RESEND_API_KEY } from 'astro:env/server';
import { subscribeHandler } from '../../lib/subscribe';

export const prerender = false;

const handle = subscribeHandler();

export const POST: APIRoute = ({ request, clientAddress }) =>
  handle(request, { HOTBAR_LAUNCHED, RESEND_API_KEY, VERCEL_ENV: process.env.VERCEL_ENV }, clientAddress);
