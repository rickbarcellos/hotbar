import type { APIRoute } from 'astro';
import { RESEND_API_KEY, RESEND_AUDIENCE_ID } from 'astro:env/server';
import { subscribeHandler } from '../../lib/subscribe';

export const prerender = false;

const handle = subscribeHandler();

export const POST: APIRoute = ({ request, clientAddress }) => handle(request, { RESEND_API_KEY, RESEND_AUDIENCE_ID }, clientAddress);
