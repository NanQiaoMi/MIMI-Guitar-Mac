import type { APIRoute } from 'astro';
import { db } from '../../../lib/db';
import { hashPassword, MAX_PASSWORD_LENGTH } from '../../../lib/auth';
import { json, readJsonOrResponse, clearSessionCookie, MAX_PHONE_LENGTH } from '../../../lib/api';
import { rateLimit, ipKey } from '../../../lib/rateLimit';
import { consumeCode } from '../../../lib/sms';

export const POST: APIRoute = async ({ request, cookies, clientAddress }) => {
  const mockSmsEnabled = import.meta.env.DEV && process.env.MIMI_ENABLE_MOCK_SMS === 'true';
  if (!mockSmsEnabled) return json({ error: '当前环境未配置真实短信服务，密码重置不可用' }, 503);
  if (!rateLimit(ipKey(request, 'reset', clientAddress), 10, 60_000)) {
    return json({ error: '尝试过于频繁，请稍后再试' }, 429);
  }
  const parsed = await readJsonOrResponse(request);
  if (!parsed.ok) return parsed.response;
  const body = parsed.data;
  const phone = String(body.phone ?? '').trim();
  const code = String(body.code ?? '').trim();
  const password = String(body.password ?? '');
  if (!phone || phone.length > MAX_PHONE_LENGTH) return json({ error: '手机号格式不正确' }, 400);
  if (!code || code.length > 16) return json({ error: '验证码格式不正确' }, 400);
  if (password.length < 6) return json({ error: '密码至少 6 位' }, 400);
  if (password.length > MAX_PASSWORD_LENGTH) {
    return json({ error: `密码长度不能超过 ${MAX_PASSWORD_LENGTH} 位` }, 400);
  }
  if (!consumeCode(phone, code)) return json({ error: '验证码错误或已过期' }, 400);
  const user = await db.user.findUnique({ where: { phone } });
  if (!user) return json({ error: '该手机号未注册' }, 404);
  await db.user.update({ where: { id: user.id }, data: { passwordHash: hashPassword(password) } });
  clearSessionCookie(cookies, request);
  return json({ ok: true, message: '密码已重置，请使用新密码重新登录' });
};
