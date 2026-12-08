import type { APIRoute } from 'astro';
import { db } from '../../../lib/db.ts';
import { signToken, verifyPassword, passwordVersion, MAX_PASSWORD_LENGTH } from '../../../lib/auth.ts';
import { json, readJsonOrResponse, setSessionCookie, MAX_ACCOUNT_LENGTH } from '../../../lib/api.ts';
import { rateLimit, ipKey } from '../../../lib/rateLimit.ts';
import { normalizeAccount } from '../../../lib/server/account.ts';
import {
  getOrCreateRequestId,
  isDatabaseUnavailableError,
  jsonError,
  logApiError,
  withRequestId,
} from '../../../lib/server/observability.ts';

export const POST: APIRoute = async ({ request, cookies, clientAddress }) => {
  const requestId = getOrCreateRequestId(request);
  if (!rateLimit(ipKey(request, 'login', clientAddress), 10, 60_000)) {
    return jsonError(429, '尝试过于频繁，请稍后再试', { code: 'RATE_LIMITED', requestId });
  }
  const parsed = await readJsonOrResponse(request);
  if (!parsed.ok) return withRequestId(parsed.response, requestId);
  const body = parsed.data;
  const { kind, value: account } = normalizeAccount(body.account);
  const password = String(body.password ?? '');
  if (!account || !password) {
    return jsonError(400, '账号与密码不能为空', { code: 'VALIDATION_ERROR', requestId });
  }
  if (account.length > MAX_ACCOUNT_LENGTH) {
    return jsonError(400, `账号长度不能超过 ${MAX_ACCOUNT_LENGTH} 位`, { code: 'VALIDATION_ERROR', requestId });
  }
  if (password.length > MAX_PASSWORD_LENGTH) {
    return jsonError(400, `密码长度不能超过 ${MAX_PASSWORD_LENGTH} 位`, { code: 'VALIDATION_ERROR', requestId });
  }
  const isEmail = kind === 'email';
  try {
    const user = isEmail
      ? await db.user.findUnique({ where: { email: account } })
      : await db.user.findUnique({ where: { phone: account } });
    if (!user || !verifyPassword(password, user.passwordHash)) {
      return jsonError(401, '账号或密码错误', { code: 'INVALID_CREDENTIALS', requestId });
    }
    setSessionCookie(cookies, signToken({ sub: user.id, pv: passwordVersion(user.passwordHash) }), request);
    return withRequestId(
      json({
        ok: true,
        user: { id: user.id, email: user.email, phone: user.phone, nickname: user.nickname, avatarUrl: user.avatarUrl, createdAt: user.createdAt },
      }),
      requestId,
    );
  } catch (error) {
    logApiError({
      route: '/api/auth/login',
      requestId,
      error,
      meta: { accountKind: kind },
    });
    if (isDatabaseUnavailableError(error)) {
      return jsonError(503, '服务暂时不可用，请稍后再试', { code: 'DATABASE_UNAVAILABLE', requestId });
    }
    return jsonError(500, '登录失败，请稍后再试', { code: 'INTERNAL_ERROR', requestId });
  }
};
