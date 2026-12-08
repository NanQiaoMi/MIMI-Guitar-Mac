import type { APIRoute } from 'astro';
import { db } from '../../../lib/db.ts';
import { hashPassword, signToken, passwordVersion, MAX_PASSWORD_LENGTH } from '../../../lib/auth.ts';
import {
  json,
  readJsonOrResponse,
  setSessionCookie,
  MAX_ACCOUNT_LENGTH,
  MAX_PHONE_LENGTH,
  MAX_NICKNAME_LENGTH,
} from '../../../lib/api.ts';
import { rateLimit, ipKey } from '../../../lib/rateLimit.ts';
import { normalizeAccount } from '../../../lib/server/account.ts';
import {
  getOrCreateRequestId,
  isDatabaseUnavailableError,
  isPrismaUniqueConstraintError,
  jsonError,
  logApiError,
  withRequestId,
} from '../../../lib/server/observability.ts';

export const POST: APIRoute = async ({ request, cookies, clientAddress }) => {
  const requestId = getOrCreateRequestId(request);
  if (!rateLimit(ipKey(request, 'register', clientAddress), 10, 60_000)) {
    return jsonError(429, '尝试过于频繁，请稍后再试', { code: 'RATE_LIMITED', requestId });
  }
  const parsed = await readJsonOrResponse(request);
  if (!parsed.ok) return withRequestId(parsed.response, requestId);
  const body = parsed.data;
  const { kind, value: account } = normalizeAccount(body.account);
  const password = String(body.password ?? '');
  const nickname = String(body.nickname ?? '').trim();
  if (!account || !password) {
    return jsonError(400, '账号与密码不能为空', { code: 'VALIDATION_ERROR', requestId });
  }
  const isEmail = kind === 'email';
  const maxAccountLen = isEmail ? MAX_ACCOUNT_LENGTH : MAX_PHONE_LENGTH;
  if (account.length > maxAccountLen) {
    return jsonError(400, `账号长度不能超过 ${maxAccountLen} 位`, { code: 'VALIDATION_ERROR', requestId });
  }
  if (password.length < 6) {
    return jsonError(400, '密码至少 6 位', { code: 'VALIDATION_ERROR', requestId });
  }
  if (password.length > MAX_PASSWORD_LENGTH) {
    return jsonError(400, `密码长度不能超过 ${MAX_PASSWORD_LENGTH} 位`, { code: 'VALIDATION_ERROR', requestId });
  }
  if (nickname.length > MAX_NICKNAME_LENGTH) {
    return jsonError(400, `昵称不能超过 ${MAX_NICKNAME_LENGTH} 字`, { code: 'VALIDATION_ERROR', requestId });
  }
  try {
    const existing = isEmail
      ? await db.user.findUnique({ where: { email: account } })
      : await db.user.findUnique({ where: { phone: account } });
    if (existing) {
      return jsonError(409, '该账号已注册', { code: 'ACCOUNT_EXISTS', requestId });
    }
    const passwordHash = hashPassword(password);
    const user = await db.user.create({
      data: isEmail
        ? { email: account, passwordHash, nickname: nickname || null }
        : { phone: account, passwordHash, nickname: nickname || null },
      select: { id: true, email: true, phone: true, nickname: true, avatarUrl: true, createdAt: true },
    });
    setSessionCookie(cookies, signToken({ sub: user.id, pv: passwordVersion(passwordHash) }), request);
    return withRequestId(json({ ok: true, user }), requestId);
  } catch (error) {
    if (isPrismaUniqueConstraintError(error)) {
      return jsonError(409, '该账号已注册', { code: 'ACCOUNT_EXISTS', requestId });
    }
    logApiError({
      route: '/api/auth/register',
      requestId,
      error,
      meta: { accountKind: kind },
    });
    if (isDatabaseUnavailableError(error)) {
      return jsonError(503, '服务暂时不可用，请稍后再试', { code: 'DATABASE_UNAVAILABLE', requestId });
    }
    return jsonError(500, '注册失败，请稍后再试', { code: 'INTERNAL_ERROR', requestId });
  }
};
