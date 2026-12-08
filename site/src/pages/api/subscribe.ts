import type { APIRoute } from 'astro';
import { CONFIRM_SECRET, RESEND_API_KEY, RESEND_SEGMENT_ID } from 'astro:env/server';
import { subscribeHandler } from '../../lib/subscribe';

export const prerender = false;

const handle = subscribeHandler();

export const POST: APIRoute = ({ request, clientAddress }) => handle(request, { CONFIRM_SECRET, RESEND_API_KEY, RESEND_SEGMENT_ID }, clientAddress);
