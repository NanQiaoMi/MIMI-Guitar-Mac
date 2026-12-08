/** 内存滑动窗口限流：带容量上限、定期过期清理与受控代理头信任（单进程；多实例需换 Redis） */

export const DEFAULT_MAX_RATE_LIMIT_ENTRIES = 10_000;
const CLEANUP_INTERVAL_MS = 60_000;
const MAX_IP_TOKEN_LENGTH = 64;

interface BucketEntry {
  timestamps: number[];
  expiresAt: number;
}

const buckets = new Map<string, BucketEntry>();
let lastCleanupAt = 0;

export function pruneExpiredBuckets(now = Date.now()): number {
  let removed = 0;
  for (const [key, entry] of buckets) {
    if (entry.expiresAt <= now) {
      buckets.delete(key);
      removed++;
    }
  }
  lastCleanupAt = now;
  return removed;
}

export function resetRateLimitBuckets(): void {
  buckets.clear();
  lastCleanupAt = 0;
}

export function getRateLimitBucketCount(): number {
  return buckets.size;
}

export interface RateLimitOptions {
  now?: number;
  maxEntries?: number;
}

export function rateLimit(
  key: string,
  limit: number,
  windowMs: number,
  options: RateLimitOptions = {},
): boolean {
  const now = options.now ?? Date.now();
  const maxEntries = Math.max(1, options.maxEntries ?? DEFAULT_MAX_RATE_LIMIT_ENTRIES);

  if (now - lastCleanupAt >= CLEANUP_INTERVAL_MS) {
    pruneExpiredBuckets(now);
  }

  const existing = buckets.get(key);
  if (existing) {
    const recent = existing.timestamps.filter((t) => now - t < windowMs);
    buckets.delete(key);
    if (recent.length >= limit) {
      const oldest = recent[0] ?? now;
      buckets.set(key, { timestamps: recent, expiresAt: oldest + windowMs });
      return false;
    }
    recent.push(now);
    buckets.set(key, { timestamps: recent, expiresAt: now + windowMs });
    return true;
  }

  if (buckets.size >= maxEntries) {
    pruneExpiredBuckets(now);
    while (buckets.size >= maxEntries) {
      const oldestKey = buckets.keys().next().value;
      if (oldestKey === undefined) break;
      buckets.delete(oldestKey);
    }
  }

  buckets.set(key, { timestamps: [now], expiresAt: now + windowMs });
  return true;
}

export function isTrustProxyEnabled(env: NodeJS.ProcessEnv = process.env): boolean {
  const raw = env.TRUST_PROXY?.trim().toLowerCase();
  return raw === '1' || raw === 'true';
}

function sanitizeClientIp(raw: string | null | undefined): string {
  if (!raw) return '';
  return raw.trim().replace(/[\r\n\s]/g, '').slice(0, MAX_IP_TOKEN_LENGTH);
}

export function ipKey(
  req: Request,
  route: string,
  clientAddress?: string,
  env: NodeJS.ProcessEnv = process.env,
): string {
  let ip = '';
  if (isTrustProxyEnabled(env)) {
    const forwarded = req.headers.get('x-forwarded-for')?.split(',')[0];
    ip = sanitizeClientIp(forwarded);
  }
  if (!ip) {
    ip = sanitizeClientIp(clientAddress) || 'local';
  }
  return route + ':' + ip;
}
