import type { APIRoute } from 'astro';
import { db } from '../../../lib/db.ts';
import { hashPassword, MAX_PASSWORD_LENGTH } from '../../../lib/auth.ts';
import { json, readJsonOrResponse, clearSessionCookie, MAX_PHONE_LENGTH } from '../../../lib/api.ts';
import { rateLimit, ipKey } from '../../../lib/rateLimit.ts';
import { consumeCode } from '../../../lib/sms.ts';
import { normalizePhone } from '../../../lib/server/account.ts';
import {
  getOrCreateRequestId,
  isDatabaseUnavailableError,
  jsonError,
  logApiError,
  withRequestId,
} from '../../../lib/server/observability.ts';

export const POST: APIRoute = async ({ request, cookies, clientAddress }) => {
  const requestId = getOrCreateRequestId(request);
  const mockSmsEnabled = import.meta.env.DEV && process.env.MIMI_ENABLE_MOCK_SMS === 'true';
  if (!mockSmsEnabled) {
    return jsonError(503, '当前环境未配置真实短信服务，密码重置不可用', { code: 'SMS_UNAVAILABLE', requestId });
  }
  if (!rateLimit(ipKey(request, 'reset', clientAddress), 10, 60_000)) {
    return jsonError(429, '尝试过于频繁，请稍后再试', { code: 'RATE_LIMITED', requestId });
  }
  const parsed = await readJsonOrResponse(request);
  if (!parsed.ok) return withRequestId(parsed.response, requestId);
  const body = parsed.data;
  const phone = normalizePhone(body.phone);
  const code = String(body.code ?? '').trim();
  const password = String(body.password ?? '');
  if (!phone || phone.length > MAX_PHONE_LENGTH) {
    return jsonError(400, '手机号格式不正确', { code: 'VALIDATION_ERROR', requestId });
  }
  if (!code || code.length > 16) {
    return jsonError(400, '验证码格式不正确', { code: 'VALIDATION_ERROR', requestId });
  }
  if (password.length < 6) {
    return jsonError(400, '密码至少 6 位', { code: 'VALIDATION_ERROR', requestId });
  }
  if (password.length > MAX_PASSWORD_LENGTH) {
    return jsonError(400, `密码长度不能超过 ${MAX_PASSWORD_LENGTH} 位`, { code: 'VALIDATION_ERROR', requestId });
  }
  if (!consumeCode(phone, code)) {
    return jsonError(400, '验证码错误或已过期', { code: 'INVALID_CODE', requestId });
  }
  try {
    const user = await db.user.findUnique({ where: { phone } });
    if (!user) return jsonError(404, '该手机号未注册', { code: 'NOT_FOUND', requestId });
    await db.user.update({ where: { id: user.id }, data: { passwordHash: hashPassword(password) } });
    clearSessionCookie(cookies, request);
    return withRequestId(json({ ok: true, message: '密码已重置，请使用新密码重新登录' }), requestId);
  } catch (error) {
    logApiError({ route: '/api/auth/reset', requestId, error });
    if (isDatabaseUnavailableError(error)) {
      return jsonError(503, '服务暂时不可用，请稍后再试', { code: 'DATABASE_UNAVAILABLE', requestId });
    }
    return jsonError(500, '密码重置失败，请稍后再试', { code: 'INTERNAL_ERROR', requestId });
  }
};
