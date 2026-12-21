import type { APIRoute } from 'astro';
import { json } from '../../lib/http';

export const prerender = false;

export const ALL: APIRoute = ({ request }) =>
  request.method === 'POST'
    ? json(410, { error: 'Signups are closed' })
    : json(405, { error: 'Method not allowed' }, { allow: 'POST' });
