import type { APIRoute } from 'astro';
import { json, clearSessionCookie } from '../../../lib/api';

export const POST: APIRoute = async ({ request, cookies }) => {
  clearSessionCookie(cookies, request);
  return json({ ok: true });
};
