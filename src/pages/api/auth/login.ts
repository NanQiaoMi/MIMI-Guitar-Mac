import type { APIRoute } from 'astro';
import { db } from '../../../lib/db.ts';
import { signToken, verifyPassword, passwordVersion, MAX_PASSWORD_LENGTH } from '../../../lib/auth.ts';
import { json, readJsonOrResponse, setSessionCookie, MAX_ACCOUNT_LENGTH } from '../../../lib/api.ts';
import { rateLimit, ipKey } from '../../../lib/rateLimit.ts';

export const POST: APIRoute = async ({ request, cookies, clientAddress }) => {
  if (!rateLimit(ipKey(request, 'login', clientAddress), 10, 60_000)) {
    return json({ error: '尝试过于频繁，请稍后再试' }, 429);
  }
  const parsed = await readJsonOrResponse(request);
  if (!parsed.ok) return parsed.response;
  const body = parsed.data;
  const account = String(body.account ?? '').trim();
  const password = String(body.password ?? '');
  if (!account || !password) return json({ error: '账号与密码不能为空' }, 400);
  if (account.length > MAX_ACCOUNT_LENGTH) {
    return json({ error: `账号长度不能超过 ${MAX_ACCOUNT_LENGTH} 位` }, 400);
  }
  if (password.length > MAX_PASSWORD_LENGTH) {
    return json({ error: `密码长度不能超过 ${MAX_PASSWORD_LENGTH} 位` }, 400);
  }
  const isEmail = account.includes('@');
  const user = isEmail
    ? await db.user.findUnique({ where: { email: account } })
    : await db.user.findUnique({ where: { phone: account } });
  if (!user || !verifyPassword(password, user.passwordHash)) {
    return json({ error: '账号或密码错误' }, 401);
  }
  setSessionCookie(cookies, signToken({ sub: user.id, pv: passwordVersion(user.passwordHash) }), request);
  return json({
    ok: true,
    user: { id: user.id, email: user.email, phone: user.phone, nickname: user.nickname, avatarUrl: user.avatarUrl, createdAt: user.createdAt },
  });
};
