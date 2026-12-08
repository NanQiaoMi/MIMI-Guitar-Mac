import { randomUUID, timingSafeEqual } from 'node:crypto';

export const REQUEST_ID_HEADER = 'x-request-id';

const SAFE_REQUEST_ID_RE = /^[A-Za-z0-9._:-]{1,128}$/;
const SENSITIVE_KEY_RE = /pass(word)?|secret|token|authorization|cookie|jwt|credential|api[-_]?key/i;

const DB_UNAVAILABLE_CODES = new Set([
  'P1001',
  'P1002',
  'P1003',
  'P1008',
  'P1017',
  'P2024',
  'ECONNREFUSED',
  'ETIMEDOUT',
  'ENOTFOUND',
  'ECONNRESET',
]);

export function sanitizeRequestId(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const trimmed = raw.trim();
  if (!trimmed || !SAFE_REQUEST_ID_RE.test(trimmed)) return null;
  return trimmed;
}

export function getOrCreateRequestId(request?: Request): string {
  const incoming = sanitizeRequestId(request?.headers.get(REQUEST_ID_HEADER));
  return incoming ?? randomUUID();
}

export function withRequestId(response: Response, requestId: string): Response {
  response.headers.set(REQUEST_ID_HEADER, requestId);
  return response;
}

function defaultErrorCode(status: number): string {
  switch (status) {
    case 400:
      return 'BAD_REQUEST';
    case 401:
      return 'UNAUTHORIZED';
    case 403:
      return 'FORBIDDEN';
    case 404:
      return 'NOT_FOUND';
    case 409:
      return 'CONFLICT';
    case 413:
      return 'PAYLOAD_TOO_LARGE';
    case 429:
      return 'RATE_LIMITED';
    case 503:
      return 'SERVICE_UNAVAILABLE';
    default:
      return status >= 500 ? 'INTERNAL_ERROR' : 'REQUEST_ERROR';
  }
}

export interface JsonErrorOptions {
  code?: string;
  requestId?: string;
  headers?: Record<string, string>;
}

export function jsonError(
  status: number,
  message: string,
  options: JsonErrorOptions = {},
): Response {
  const requestId = sanitizeRequestId(options.requestId) ?? randomUUID();
  const code = options.code ?? defaultErrorCode(status);
  const headers: Record<string, string> = {
    'content-type': 'application/json; charset=utf-8',
    [REQUEST_ID_HEADER]: requestId,
    ...(options.headers ?? {}),
  };
  return new Response(
    JSON.stringify({
      ok: false,
      error: message,
      code,
      requestId,
    }),
    { status, headers },
  );
}

function sanitizeMetaValue(value: unknown, depth = 0): unknown {
  if (value === null || value === undefined) return value;
  if (typeof value === 'string') {
    return value.length > 500 ? `${value.slice(0, 500)}…` : value;
  }
  if (typeof value === 'number' || typeof value === 'boolean') return value;
  if (depth >= 4) return '[TRUNCATED]';
  if (Array.isArray(value)) {
    return value.slice(0, 20).map((item) => sanitizeMetaValue(item, depth + 1));
  }
  if (typeof value === 'object') {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      if (SENSITIVE_KEY_RE.test(k)) {
        out[k] = '[REDACTED]';
      } else {
        out[k] = sanitizeMetaValue(v, depth + 1);
      }
    }
    return out;
  }
  return String(value);
}

function serializeError(error: unknown): { name: string; message: string; code?: string } {
  if (error instanceof Error) {
    const record = error as Error & { code?: unknown };
    const code = typeof record.code === 'string' || typeof record.code === 'number'
      ? String(record.code)
      : undefined;
    return {
      name: error.name || 'Error',
      message: error.message.slice(0, 500),
      ...(code ? { code } : {}),
    };
  }
  if (error && typeof error === 'object') {
    const record = error as Record<string, unknown>;
    const name = typeof record.name === 'string' ? record.name : 'Error';
    const message = typeof record.message === 'string' ? record.message.slice(0, 500) : 'Unknown error';
    const code = typeof record.code === 'string' || typeof record.code === 'number'
      ? String(record.code)
      : undefined;
    return { name, message, ...(code ? { code } : {}) };
  }
  return { name: 'Error', message: String(error).slice(0, 500) };
}

export interface ApiErrorLogContext {
  route: string;
  requestId: string;
  error: unknown;
  meta?: Record<string, unknown>;
}

export function logApiError(context: ApiErrorLogContext): void {
  const payload: Record<string, unknown> = {
    level: 'error',
    timestamp: new Date().toISOString(),
    route: context.route,
    requestId: context.requestId,
    error: serializeError(context.error),
  };
  if (context.meta && Object.keys(context.meta).length > 0) {
    payload.meta = sanitizeMetaValue(context.meta);
  }
  console.error(JSON.stringify(payload));
}

export function isPrismaUniqueConstraintError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  return (error as { code?: unknown }).code === 'P2002';
}

export function isDatabaseUnavailableError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const record = error as { name?: unknown; code?: unknown };
  if (record.name === 'PrismaClientInitializationError' || record.name === 'PrismaClientRustPanicError') {
    return true;
  }
  if (typeof record.code === 'string' && DB_UNAVAILABLE_CODES.has(record.code)) {
    return true;
  }
  return false;
}

export function constantTimeTokenEqual(provided: string, expected: string): boolean {
  const a = Buffer.from(provided, 'utf8');
  const b = Buffer.from(expected, 'utf8');
  if (a.length !== b.length) {
    timingSafeEqual(b, b);
    return false;
  }
  return timingSafeEqual(a, b);
}
