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

export const POST: APIRoute = async ({ request, cookies, clientAddress }) => {
  if (!rateLimit(ipKey(request, 'register', clientAddress), 10, 60_000)) {
    return json({ error: '尝试过于频繁，请稍后再试' }, 429);
  }
  const parsed = await readJsonOrResponse(request);
  if (!parsed.ok) return parsed.response;
  const body = parsed.data;
  const account = String(body.account ?? '').trim();
  const password = String(body.password ?? '');
  const nickname = String(body.nickname ?? '').trim();
  if (!account || !password) return json({ error: '账号与密码不能为空' }, 400);
  const isEmail = account.includes('@');
  const maxAccountLen = isEmail ? MAX_ACCOUNT_LENGTH : MAX_PHONE_LENGTH;
  if (account.length > maxAccountLen) {
    return json({ error: `账号长度不能超过 ${maxAccountLen} 位` }, 400);
  }
  if (password.length < 6) return json({ error: '密码至少 6 位' }, 400);
  if (password.length > MAX_PASSWORD_LENGTH) {
    return json({ error: `密码长度不能超过 ${MAX_PASSWORD_LENGTH} 位` }, 400);
  }
  if (nickname.length > MAX_NICKNAME_LENGTH) {
    return json({ error: `昵称不能超过 ${MAX_NICKNAME_LENGTH} 字` }, 400);
  }
  const existing = isEmail
    ? await db.user.findUnique({ where: { email: account } })
    : await db.user.findUnique({ where: { phone: account } });
  if (existing) return json({ error: '该账号已注册' }, 409);
  const passwordHash = hashPassword(password);
  const user = await db.user.create({
    data: isEmail
      ? { email: account, passwordHash, nickname: nickname || null }
      : { phone: account, passwordHash, nickname: nickname || null },
    select: { id: true, email: true, phone: true, nickname: true, avatarUrl: true, createdAt: true },
  });
  setSessionCookie(cookies, signToken({ sub: user.id, pv: passwordVersion(passwordHash) }), request);
  return json({ ok: true, user });
};
