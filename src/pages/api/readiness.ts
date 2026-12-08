import type { APIRoute } from 'astro';
import { join } from 'node:path';
import { db } from '../../lib/db.ts';
import { evaluateCatalogReadiness, isReadinessAuthorized } from '../../lib/server/readiness.ts';
import {
  getOrCreateRequestId,
  jsonError,
  logApiError,
  REQUEST_ID_HEADER,
} from '../../lib/server/observability.ts';

/** Catalog readiness is separate from liveness and samples at most 20 local assets per type. */
export const GET: APIRoute = async ({ request }) => {
  const requestId = getOrCreateRequestId(request);
  if (!isReadinessAuthorized(request)) {
    return jsonError(401, 'Unauthorized', {
      code: 'UNAUTHORIZED',
      requestId,
      headers: { 'cache-control': 'no-store' },
    });
  }
  try {
    const result = await evaluateCatalogReadiness({
      database: db,
      storageRoot: join(process.cwd(), 'public', 'storage'),
      publicRoot: join(process.cwd(), 'public'),
      migrationsRoot: join(process.cwd(), 'prisma', 'migrations'),
    });
    return new Response(JSON.stringify(result), {
      status: result.status === 'ready' ? 200 : 503,
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-store',
        [REQUEST_ID_HEADER]: requestId,
      },
    });
  } catch (error) {
    logApiError({ route: '/api/readiness', requestId, error });
    return jsonError(503, 'Readiness check failed', {
      code: 'READINESS_ERROR',
      requestId,
      headers: { 'cache-control': 'no-store' },
    });
  }
};
