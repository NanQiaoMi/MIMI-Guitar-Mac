import crypto from 'node:crypto';

/** 认证与令牌工具：内置 crypto 实现 scrypt 密码哈希 + HMAC-SHA256 JWT，无第三方依赖 */

export const MIN_JWT_SECRET_LENGTH = 32;
export const MAX_PASSWORD_LENGTH = 128;
const DEV_PLACEHOLDER_SECRET = 'mimi-guitar-dev-secret-change-me';
const TOKEN_TTL = 7 * 24 * 3600; // 7 天
const COOKIE_NAME = 'mimi_token';

const globalForJwt = globalThis as unknown as { __mimiEphemeralDevJwtSecret?: string };

function getEphemeralDevSecret(): string {
  if (!globalForJwt.__mimiEphemeralDevJwtSecret) {
    globalForJwt.__mimiEphemeralDevJwtSecret = crypto.randomBytes(32).toString('hex');
  }
  return globalForJwt.__mimiEphemeralDevJwtSecret;
}

/**
 * 解析并校验 JWT_SECRET：
 * - 设置了 JWT_SECRET 时必须满足最小长度（>= 32 字符），且生产环境禁止使用历史占位弱密钥。
 * - 未设置 JWT_SECRET 时，仅允许显式本地开发/测试环境（NODE_ENV=development|test）使用进程内随机临时密钥，
 *   绝不在 production、staging 或未设置 NODE_ENV 时回退到硬编码弱密钥。
 */
export function getJwtSecret(env: NodeJS.ProcessEnv = process.env): string {
  const configured = env.JWT_SECRET?.trim();
  const nodeEnv = env.NODE_ENV?.trim().toLowerCase();

  if (configured) {
    if (configured.length < MIN_JWT_SECRET_LENGTH) {
      throw new Error(`JWT_SECRET 长度不足，至少需要 ${MIN_JWT_SECRET_LENGTH} 个字符`);
    }
    if (nodeEnv === 'production' && configured === DEV_PLACEHOLDER_SECRET) {
      throw new Error('生产环境禁止使用默认占位 JWT_SECRET');
    }
    return configured;
  }

  if (nodeEnv === 'development' || nodeEnv === 'test') {
    return getEphemeralDevSecret();
  }

  throw new Error('必须设置 JWT_SECRET 环境变量（仅本地 development/test 环境可自动使用临时密钥）');
}

export function hashPassword(password: string): string {
  if (typeof password !== 'string' || password.length === 0) {
    throw new Error('密码不能为空');
  }
  if (password.length > MAX_PASSWORD_LENGTH) {
    throw new Error(`密码长度不能超过 ${MAX_PASSWORD_LENGTH} 位`);
  }
  const salt = crypto.randomBytes(16).toString('hex');
  const hash = crypto.scryptSync(password, salt, 64).toString('hex');
  return salt + ':' + hash;
}

export function verifyPassword(password: string, stored: string): boolean {
  if (typeof password !== 'string' || password.length === 0 || password.length > MAX_PASSWORD_LENGTH) {
    return false;
  }
  const parts = stored.split(':');
  if (parts.length !== 2) return false;
  const [salt, hash] = parts;
  if (!salt || !hash || !/^[0-9a-f]+$/i.test(hash) || hash.length % 2 !== 0) return false;
  const test = crypto.scryptSync(password, salt, 64);
  const expected = Buffer.from(hash, 'hex');
  return test.length === expected.length && crypto.timingSafeEqual(test, expected);
}

/**
 * 基于 passwordHash 派生不可逆短指纹（pv），写入 JWT 用于密码重置后立即失效旧令牌。
 * 无需变更数据库 schema；修改/重置密码会生成新 salt 与新 hash，旧令牌立即失效。
 */
export function passwordVersion(passwordHash: string): string {
  return crypto
    .createHash('sha256')
    .update(`mimi-pv-v1:${passwordHash}`)
    .digest('base64url')
    .slice(0, 16);
}

export function matchesPasswordVersion(tokenPv: unknown, passwordHash: string): boolean {
  if (typeof tokenPv !== 'string' || tokenPv.length === 0 || typeof passwordHash !== 'string' || passwordHash.length === 0) {
    return false;
  }
  const expected = passwordVersion(passwordHash);
  const a = Buffer.from(tokenPv);
  const b = Buffer.from(expected);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

function b64url(o: unknown): string {
  return Buffer.from(JSON.stringify(o)).toString('base64url');
}

export interface TokenPayload {
  sub: string;
  pv?: string;
  [k: string]: unknown;
}

export function signToken(payload: TokenPayload, env: NodeJS.ProcessEnv = process.env): string {
  const secret = getJwtSecret(env);
  const header = { alg: 'HS256', typ: 'JWT' };
  const nowSec = Math.floor(Date.now() / 1000);
  const body = { ...payload, iat: nowSec, exp: nowSec + TOKEN_TTL };
  const data = b64url(header) + '.' + b64url(body);
  const sig = crypto.createHmac('sha256', secret).update(data).digest('base64url');
  return data + '.' + sig;
}

export function verifyToken(token: string, env: NodeJS.ProcessEnv = process.env): TokenPayload | null {
  const secret = getJwtSecret(env);
  const parts = token.split('.');
  if (parts.length !== 3) return null;
  const data = parts[0] + '.' + parts[1];
  const sig = crypto.createHmac('sha256', secret).update(data).digest('base64url');
  const a = Buffer.from(sig);
  const b = Buffer.from(parts[2]);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;
  try {
    const header = JSON.parse(Buffer.from(parts[0], 'base64url').toString('utf8')) as Record<string, unknown>;
    if (header?.alg !== 'HS256' || header?.typ !== 'JWT') return null;
    const payload = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8')) as TokenPayload;
    if (!payload || typeof payload !== 'object') return null;
    if (typeof payload.exp !== 'number' || payload.exp < Date.now() / 1000) return null;
    return payload;
  } catch {
    return null;
  }
}

export { COOKIE_NAME, TOKEN_TTL };
