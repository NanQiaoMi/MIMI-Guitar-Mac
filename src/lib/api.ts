import { db } from './db.ts';
import {
  verifyToken,
  COOKIE_NAME,
  matchesPasswordVersion,
  MAX_PASSWORD_LENGTH,
  type TokenPayload,
} from './auth.ts';
import type { AstroCookies } from 'astro';

/** API 通用工具：JSON 响应、限长请求体解析、动态安全 Cookie 与会话解析 */

export const DEFAULT_MAX_JSON_BODY_BYTES = 1024 * 1024; // 1 MiB
export const MAX_ARTICLE_TITLE_LENGTH = 100;
export const MAX_ARTICLE_CATEGORY_LENGTH = 50;
export const MAX_ARTICLE_CONTENT_LENGTH = 100_000;
export const MAX_SEARCH_QUERY_LENGTH = 200;
export const MAX_ACCOUNT_LENGTH = 254;
export const MAX_PHONE_LENGTH = 32;
export const MAX_NICKNAME_LENGTH = 50;
export { MAX_PASSWORD_LENGTH };

export class PayloadTooLargeError extends Error {
  readonly status = 413;
  readonly maxBytes: number;

  constructor(maxBytes: number) {
    super(`请求体大小超过上限 (${maxBytes} 字节)`);
    this.name = 'PayloadTooLargeError';
    this.maxBytes = maxBytes;
  }
}

export function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8' },
  });
}

export async function readJson(
  req: Request,
  maxBytes = DEFAULT_MAX_JSON_BODY_BYTES,
): Promise<Record<string, unknown>> {
  const contentLength = req.headers.get('content-length');
  if (contentLength !== null) {
    const parsedLength = Number(contentLength);
    if (Number.isFinite(parsedLength) && parsedLength > maxBytes) {
      throw new PayloadTooLargeError(maxBytes);
    }
  }

  if (!req.body) return {};
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let totalBytes = 0;

  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      totalBytes += value.byteLength;
      if (totalBytes > maxBytes) {
        await reader.cancel().catch(() => {});
        throw new PayloadTooLargeError(maxBytes);
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }

  if (totalBytes === 0) return {};
  const combined = new Uint8Array(totalBytes);
  let offset = 0;
  for (const chunk of chunks) {
    combined.set(chunk, offset);
    offset += chunk.byteLength;
  }

  try {
    const parsed = JSON.parse(new TextDecoder().decode(combined));
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
    return {};
  } catch {
    return {};
  }
}

export async function readJsonOrResponse(
  req: Request,
  maxBytes = DEFAULT_MAX_JSON_BODY_BYTES,
): Promise<{ ok: true; data: Record<string, unknown> } | { ok: false; response: Response }> {
  try {
    const data = await readJson(req, maxBytes);
    return { ok: true, data };
  } catch (error) {
    if (error instanceof PayloadTooLargeError) {
      return { ok: false, response: json({ error: '请求体过大，请精简后重试' }, 413) };
    }
    throw error;
  }
}

export function shouldUseSecureCookie(
  request?: Request,
  env: NodeJS.ProcessEnv = process.env,
): boolean {
  if (env.NODE_ENV?.trim().toLowerCase() === 'production') return true;
  if (request) {
    try {
      if (new URL(request.url).protocol === 'https:') return true;
    } catch {
      // ignore malformed URL
    }
    const forwardedProto = request.headers.get('x-forwarded-proto')?.split(',')[0]?.trim().toLowerCase();
    if (forwardedProto === 'https') return true;
  }
  return false;
}

export function setSessionCookie(cookies: AstroCookies, token: string, request?: Request): void {
  cookies.set(COOKIE_NAME, token, {
    httpOnly: true,
    sameSite: 'lax',
    path: '/',
    maxAge: 7 * 24 * 3600,
    secure: shouldUseSecureCookie(request),
  });
}

export function clearSessionCookie(cookies: AstroCookies, request?: Request): void {
  cookies.set(COOKIE_NAME, '', {
    httpOnly: true,
    sameSite: 'lax',
    path: '/',
    maxAge: 0,
    secure: shouldUseSecureCookie(request),
  });
}

export interface SessionUserRecord {
  id: string;
  email: string | null;
  phone: string | null;
  nickname: string | null;
  avatarUrl: string | null;
  createdAt: Date;
  passwordHash: string;
}

export type PublicSessionUser = Omit<SessionUserRecord, 'passwordHash'>;

/**
 * 校验会话令牌并核对用户当前密码指纹（pv）：
 * 缺失 pv 或与数据库当前 passwordHash 指纹不匹配的令牌一律拒绝（密码重置后旧令牌即刻失效）。
 */
export async function resolveSessionUser(
  token: string | undefined,
  findUser: (id: string) => Promise<SessionUserRecord | null>,
  env: NodeJS.ProcessEnv = process.env,
): Promise<PublicSessionUser | null> {
  if (!token) return null;
  let payload: TokenPayload | null;
  try {
    payload = verifyToken(token, env);
  } catch {
    return null;
  }
  if (!payload || typeof payload.sub !== 'string' || typeof payload.pv !== 'string') return null;
  try {
    const user = await findUser(payload.sub);
    if (!user || !matchesPasswordVersion(payload.pv, user.passwordHash)) return null;
    const { passwordHash: _passwordHash, ...publicUser } = user;
    return publicUser;
  } catch {
    return null;
  }
}

export async function currentUser(cookies: AstroCookies): Promise<PublicSessionUser | null> {
  const token = cookies.get(COOKIE_NAME)?.value;
  return resolveSessionUser(token, (id) =>
    db.user.findUnique({
      where: { id },
      select: {
        id: true,
        email: true,
        phone: true,
        nickname: true,
        avatarUrl: true,
        createdAt: true,
        passwordHash: true,
      },
    })
  );
}
