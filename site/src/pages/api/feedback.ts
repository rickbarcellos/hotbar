import type { APIRoute } from 'astro';
import { LINEAR_API_KEY, RESEND_API_KEY } from 'astro:env/server';
import { feedbackHandler } from '../../lib/feedback';

export const prerender = false;

const handle = feedbackHandler();

export const POST: APIRoute = ({ request, clientAddress }) => handle(request, { RESEND_API_KEY, LINEAR_API_KEY }, clientAddress);
