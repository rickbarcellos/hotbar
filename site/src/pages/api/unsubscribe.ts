import type { APIRoute } from 'astro';
import { CONFIRM_SECRET, RESEND_API_KEY } from 'astro:env/server';
import { unsubscribeHandler } from '../../lib/subscribe';

export const prerender = false;

const handle = unsubscribeHandler();

export const POST: APIRoute = ({ request, clientAddress }) => handle(request, { CONFIRM_SECRET, RESEND_API_KEY }, clientAddress);
export const ALL = POST;
