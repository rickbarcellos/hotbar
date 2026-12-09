import type { APIRoute } from 'astro';
import { CONFIRM_SECRET, RESEND_API_KEY } from 'astro:env/server';
import { skipHandler } from '../../lib/subscribe';

export const prerender = false;

const handle = skipHandler();

export const POST: APIRoute = ({ request, clientAddress }) => handle(request, { CONFIRM_SECRET, RESEND_API_KEY }, clientAddress);
export const ALL = POST;
