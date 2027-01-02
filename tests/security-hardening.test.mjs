import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { deflateSync } from 'node:zlib';

import { escapeHtml, formatInlineHtml } from '../src/lib/articleHtml.ts';
import {
  getJwtSecret,
  hashPassword,
  verifyPassword,
  passwordVersion,
  matchesPasswordVersion,
  signToken,
  verifyToken,
  MAX_PASSWORD_LENGTH,
  MIN_JWT_SECRET_LENGTH,
} from '../src/lib/auth.ts';
import {
  readJson,
  readJsonOrResponse,
  PayloadTooLargeError,
  shouldUseSecureCookie,
  resolveSessionUser,
  DEFAULT_MAX_JSON_BODY_BYTES,
  MAX_SEARCH_QUERY_LENGTH,
} from '../src/lib/api.ts';
import {
  rateLimit,
  ipKey,
  pruneExpiredBuckets,
  resetRateLimitBuckets,
  getRateLimitBucketCount,
} from '../src/lib/rateLimit.ts';
import { OUR_KEY, OUR_MAGIC, xorBytes } from '../src/lib/ibe.ts';
import {
  decodeIbeToJsonNode,
  encodeJsonToIbeNode,
  inflateWithLimitNode,
  MAX_IBE_DECOMPRESSED_BYTES,
} from '../src/lib/ibe.node.ts';
import { decodeIbeToJsonBrowser, inflateDeflate } from '../src/lib/ibe.browser.ts';
import { readBoundedScoreFile } from '../src/lib/scoreDownload.ts';
import { BackupValidationError } from '../src/lib/personal/backup.ts';
import { GET as searchGet } from '../src/pages/api/search.ts';
import { POST as loginPost } from '../src/pages/api/auth/login.ts';
import { POST as registerPost } from '../src/pages/api/auth/register.ts';

function buildMimiContainerFromRawBytes(rawUncompressed) {
  const deflated = deflateSync(rawUncompressed);
  const xored = xorBytes(new Uint8Array(deflated), OUR_KEY);
  const magic = new TextEncoder().encode(OUR_MAGIC);
  const out = new Uint8Array(magic.length + xored.length);
  out.set(magic, 0);
  out.set(new Uint8Array(xored.buffer, xored.byteOffset, xored.length), magic.length);
  return out;
}

// ---------------------------------------------------------------------------
// WEB-01: Article Stored XSS & Publishing Guard
// ---------------------------------------------------------------------------

test('WEB-01: formatInlineHtml escapes HTML/SVG/script payloads while preserving bold and code formatting', () => {
  const imgXss = formatInlineHtml('<img src=x onerror=alert(1)>');
  assert.equal(imgXss, '&lt;img src=x onerror=alert(1)&gt;');
  assert.ok(!imgXss.includes('<img'));

  const svgXss = formatInlineHtml('<svg onload="alert(\'xss\')"></svg>');
  assert.equal(svgXss, '&lt;svg onload=&quot;alert(&#39;xss&#39;)&quot;&gt;&lt;/svg&gt;');
  assert.ok(!svgXss.includes('<svg'));

  const scriptXss = formatInlineHtml('<script>alert(1)</script>');
  assert.equal(scriptXss, '&lt;script&gt;alert(1)&lt;/script&gt;');
  assert.ok(!scriptXss.includes('<script>'));

  const formatted = formatInlineHtml('按 **空格键** 或 `Space` 切换 & 对比');
  assert.ok(formatted.includes('<strong>空格键</strong>'));
  assert.ok(formatted.includes('<kbd class='));
  assert.ok(formatted.includes('>Space</kbd>'));
  assert.ok(formatted.includes('&amp;'));

  const nestedXss = formatInlineHtml('**<img src=x onerror=alert(1)>** 与 `<svg onload=alert(1)>`');
  assert.ok(nestedXss.includes('<strong>&lt;img src=x onerror=alert(1)&gt;</strong>'));
  assert.ok(nestedXss.includes('&lt;svg onload=alert(1)&gt;</kbd>'));
  assert.ok(!nestedXss.includes('<img'));
  assert.ok(!nestedXss.includes('<svg'));

  assert.equal(escapeHtml(`& < > " '`), '&amp; &lt; &gt; &quot; &#39;');
});

// ---------------------------------------------------------------------------
// WEB-02: Session Cookie & JWT Lifecycle Hardening
// ---------------------------------------------------------------------------

test('WEB-02: shouldUseSecureCookie enables secure in production or HTTPS and disables only on local HTTP dev', () => {
  const httpReq = new Request('http://localhost:4321/api/auth/login');
  const httpsReq = new Request('https://mimi.example.com/api/auth/login');
  const proxiedHttpsReq = new Request('http://127.0.0.1:4321/api/auth/login', {
    headers: { 'x-forwarded-proto': 'https, http' },
  });

  assert.equal(shouldUseSecureCookie(httpReq, { NODE_ENV: 'production' }), true);
  assert.equal(shouldUseSecureCookie(undefined, { NODE_ENV: 'production' }), true);
  assert.equal(shouldUseSecureCookie(httpsReq, { NODE_ENV: 'development' }), true);
  assert.equal(shouldUseSecureCookie(proxiedHttpsReq, { NODE_ENV: 'development' }), true);
  assert.equal(shouldUseSecureCookie(httpReq, { NODE_ENV: 'development' }), false);
  assert.equal(shouldUseSecureCookie(httpReq, { NODE_ENV: 'test' }), false);
});

test('WEB-02: JWT_SECRET rejects missing secret outside dev/test, weak length, and prod placeholder', () => {
  assert.throws(() => getJwtSecret({ NODE_ENV: 'production' }), /JWT_SECRET/);
  assert.throws(() => getJwtSecret({ NODE_ENV: 'staging' }), /JWT_SECRET/);
  assert.throws(() => getJwtSecret({}), /JWT_SECRET/);
  assert.throws(() => getJwtSecret({ JWT_SECRET: 'too-short-secret' }), new RegExp(String(MIN_JWT_SECRET_LENGTH)));
  assert.throws(
    () => getJwtSecret({ NODE_ENV: 'production', JWT_SECRET: 'mimi-guitar-dev-secret-change-me' }),
    /默认占位|JWT_SECRET/,
  );

  const validSecret = 'a'.repeat(MIN_JWT_SECRET_LENGTH);
  assert.equal(getJwtSecret({ NODE_ENV: 'production', JWT_SECRET: validSecret }), validSecret);

  const devSecret = getJwtSecret({ NODE_ENV: 'development' });
  assert.ok(devSecret.length >= MIN_JWT_SECRET_LENGTH);
  assert.notEqual(devSecret, 'mimi-guitar-dev-secret-change-me');
});

test('WEB-02: password reset invalidates previously issued JWTs via pv fingerprint', async () => {
  const env = { NODE_ENV: 'production', JWT_SECRET: '0123456789abcdef0123456789abcdef' };
  const initialHash = hashPassword('initial-secret-123');
  const userRecord = {
    id: 'user-1',
    email: 'player@example.com',
    phone: null,
    nickname: 'Guitarist',
    avatarUrl: null,
    createdAt: new Date('2026-01-01T00:00:00.000Z'),
    passwordHash: initialHash,
  };

  const oldToken = signToken({ sub: userRecord.id, pv: passwordVersion(userRecord.passwordHash) }, env);
  const resolvedBefore = await resolveSessionUser(oldToken, async () => userRecord, env);
  assert.ok(resolvedBefore);
  assert.equal(resolvedBefore.id, 'user-1');
  assert.equal('passwordHash' in resolvedBefore, false);

  // Legacy token without pv is rejected
  const legacyToken = signToken({ sub: userRecord.id }, env);
  assert.equal(await resolveSessionUser(legacyToken, async () => userRecord, env), null);

  // Simulate password reset (even with a new password, salt+hash changes)
  const resetHash = hashPassword('new-secret-456');
  assert.equal(matchesPasswordVersion(passwordVersion(initialHash), resetHash), false);
  const updatedRecord = { ...userRecord, passwordHash: resetHash };

  // Old JWT is immediately rejected
  assert.equal(await resolveSessionUser(oldToken, async () => updatedRecord, env), null);

  // New JWT issued after reset works
  const newToken = signToken({ sub: updatedRecord.id, pv: passwordVersion(updatedRecord.passwordHash) }, env);
  const resolvedAfter = await resolveSessionUser(newToken, async () => updatedRecord, env);
  assert.ok(resolvedAfter);
  assert.equal(resolvedAfter.id, 'user-1');

  // Verify token signature & alg guard
  const [h, p] = newToken.split('.');
  const fakeHeader = Buffer.from(JSON.stringify({ alg: 'none', typ: 'JWT' })).toString('base64url');
  assert.equal(verifyToken(`${fakeHeader}.${p}.`, env), null);
  assert.equal(verifyToken(`${h}.${p}.tampered`, env), null);
});

// ---------------------------------------------------------------------------
// WEB-03: Rate Limiter Hardening
// ---------------------------------------------------------------------------

test('WEB-03: rateLimit enforces bounded Map capacity and TTL eviction', () => {
  resetRateLimitBuckets();
  const baseNow = 1_000_000;

  for (let i = 0; i < 80; i++) {
    assert.equal(rateLimit(`k:${i}`, 5, 10_000, { now: baseNow + i, maxEntries: 50 }), true);
  }
  assert.ok(getRateLimitBucketCount() <= 50, `Expected <= 50 entries, got ${getRateLimitBucketCount()}`);

  // All previous entries expire after windowMs (10_000 ms)
  const removed = pruneExpiredBuckets(baseNow + 20_000);
  assert.equal(removed, 50);
  assert.equal(getRateLimitBucketCount(), 0);

  // Sliding window enforces limit and recovers after window passes
  assert.equal(rateLimit('login:1.1.1.1', 2, 1000, { now: baseNow }), true);
  assert.equal(rateLimit('login:1.1.1.1', 2, 1000, { now: baseNow + 100 }), true);
  assert.equal(rateLimit('login:1.1.1.1', 2, 1000, { now: baseNow + 200 }), false);
  assert.equal(rateLimit('login:1.1.1.1', 2, 1000, { now: baseNow + 1100 }), true);

  resetRateLimitBuckets();
});

test('WEB-03: ipKey ignores x-forwarded-for unless TRUST_PROXY is explicitly enabled', () => {
  const spoofedReq = new Request('http://localhost:4321/api/auth/login', {
    headers: { 'x-forwarded-for': '203.0.113.9, 10.0.0.1' },
  });

  assert.equal(ipKey(spoofedReq, 'login', '192.168.1.50', {}), 'login:192.168.1.50');
  assert.equal(ipKey(spoofedReq, 'login', '192.168.1.50', { TRUST_PROXY: '0' }), 'login:192.168.1.50');
  assert.equal(ipKey(spoofedReq, 'login', '192.168.1.50', { TRUST_PROXY: 'false' }), 'login:192.168.1.50');
  assert.equal(ipKey(spoofedReq, 'login', undefined, {}), 'login:local');

  assert.equal(ipKey(spoofedReq, 'login', '192.168.1.50', { TRUST_PROXY: '1' }), 'login:203.0.113.9');
  assert.equal(ipKey(spoofedReq, 'login', '192.168.1.50', { TRUST_PROXY: 'true' }), 'login:203.0.113.9');
});

// ---------------------------------------------------------------------------
// WEB-04: Unified Request Body & Field Length Limits
// ---------------------------------------------------------------------------

test('WEB-04: readJson enforces byte limit (413) for both Content-Length and chunked streams', async () => {
  const okReq = new Request('http://localhost/api/test', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ hello: 'world' }),
  });
  assert.deepEqual(await readJson(okReq, 1024), { hello: 'world' });

  // Content-Length header over limit
  const headerOversized = new Request('http://localhost/api/test', {
    method: 'POST',
    headers: { 'content-type': 'application/json', 'content-length': String(DEFAULT_MAX_JSON_BODY_BYTES + 1) },
    body: '{}',
  });
  await assert.rejects(() => readJson(headerOversized), (err) => {
    assert.ok(err instanceof PayloadTooLargeError);
    assert.equal(err.status, 413);
    return true;
  });

  // Streaming body without Content-Length exceeding limit
  const bigChunk = new Uint8Array(2048).fill(97); // 'a'
  const stream = new ReadableStream({
    start(controller) {
      controller.enqueue(bigChunk);
      controller.close();
    },
  });
  const streamOversized = new Request('http://localhost/api/test', {
    method: 'POST',
    body: stream,
    duplex: 'half',
  });
  const result = await readJsonOrResponse(streamOversized, 1024);
  assert.equal(result.ok, false);
  assert.equal(result.response.status, 413);
});

test('WEB-04: password length limit prevents scrypt DoS and API routes reject oversized inputs', async () => {
  const tooLongPassword = 'p'.repeat(MAX_PASSWORD_LENGTH + 1);
  assert.throws(() => hashPassword(tooLongPassword), /128/);

  const validHash = hashPassword('valid-password');
  assert.equal(verifyPassword(tooLongPassword, validHash), false);
  assert.equal(verifyPassword('valid-password', validHash), true);

  resetRateLimitBuckets();
  const loginRes = await loginPost({
    request: new Request('http://localhost/api/auth/login', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ account: 'user@example.com', password: tooLongPassword }),
    }),
    cookies: { set() {}, get() { return undefined; } },
    clientAddress: '127.0.0.1',
  });
  assert.equal(loginRes.status, 400);

  const registerOversizedRes = await registerPost({
    request: new Request('http://localhost/api/auth/register', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ account: 'user@example.com', password: 'valid-password', nickname: 'n'.repeat(51) }),
    }),
    cookies: { set() {}, get() { return undefined; } },
    clientAddress: '127.0.0.2',
  });
  assert.equal(registerOversizedRes.status, 400);

  const searchTooLongRes = await searchGet({
    request: new Request(`http://localhost/api/search?q=${'a'.repeat(MAX_SEARCH_QUERY_LENGTH + 1)}`),
  });
  assert.equal(searchTooLongRes.status, 400);
});

// ---------------------------------------------------------------------------
// WEB-05: IBE Decompression Bomb Cap
// ---------------------------------------------------------------------------

test('WEB-05: IBE Node and Browser decoders reject decompression bombs exceeding size cap', async () => {
  // 33 MiB of zeros compresses to ~33 KiB, exceeding the default 32 MiB cap
  const bomb33MiB = new Uint8Array(MAX_IBE_DECOMPRESSED_BYTES + 1024 * 1024);
  const bombContainer = buildMimiContainerFromRawBytes(bomb33MiB);
  assert.ok(bombContainer.byteLength < 100_000, 'Compressed bomb should be small');

  assert.throws(() => decodeIbeToJsonNode(bombContainer), /安全上限/);
  await assert.rejects(() => decodeIbeToJsonBrowser(bombContainer), /安全上限/);

  // Direct low-cap test for inflateWithLimitNode and inflateDeflate
  const raw200K = new TextEncoder().encode('x'.repeat(200_000));
  const deflated200K = new Uint8Array(deflateSync(raw200K));
  assert.throws(() => inflateWithLimitNode(deflated200K, 64_000), /安全上限/);
  await assert.rejects(() => inflateDeflate(deflated200K, 64_000), /安全上限/);

  // Valid small payload still inflates fine
  const smallPayload = encodeJsonToIbeNode({
    title: 'Size Cap OK',
    masterbars: [{ timesignaturenumerator: 4, timesignaturedenominator: 4 }],
    tracks: [{ staves: [{ bars: [{ voices: [{ beats: [] }] }] }] }],
  });
  assert.equal(decodeIbeToJsonNode(smallPayload).title, 'Size Cap OK');
  assert.equal((await decodeIbeToJsonBrowser(smallPayload)).title, 'Size Cap OK');
});

// ---------------------------------------------------------------------------
// WEB-09: Download File Size Cap & Clean Open/Stat
// ---------------------------------------------------------------------------

test('WEB-09: readBoundedScoreFile handles missing, directory, empty, oversized, and valid files cleanly', async () => {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'mimi-score-dl-'));
  try {
    const missing = await readBoundedScoreFile(path.join(tmpDir, 'nope.ibe'), 1024);
    assert.equal(missing.ok, false);
    assert.equal(missing.status, 404);

    const dirRes = await readBoundedScoreFile(tmpDir, 1024);
    assert.equal(dirRes.ok, false);
    assert.equal(dirRes.status, 422);

    const emptyFile = path.join(tmpDir, 'empty.ibe');
    await fs.writeFile(emptyFile, Buffer.alloc(0));
    const emptyRes = await readBoundedScoreFile(emptyFile, 1024);
    assert.equal(emptyRes.ok, false);
    assert.equal(emptyRes.status, 422);

    const bigFile = path.join(tmpDir, 'big.ibe');
    await fs.writeFile(bigFile, Buffer.alloc(2048, 0x41));
    const bigRes = await readBoundedScoreFile(bigFile, 1024);
    assert.equal(bigRes.ok, false);
    assert.equal(bigRes.status, 413);

    const okFile = path.join(tmpDir, 'ok.ibe');
    await fs.writeFile(okFile, Buffer.from('MIMI-OK'));
    const okRes = await readBoundedScoreFile(okFile, 1024);
    assert.equal(okRes.ok, true);
    assert.equal(new TextDecoder().decode(okRes.data), 'MIMI-OK');
  } finally {
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
});

// ---------------------------------------------------------------------------
// WEB-11: BackupValidationError preserves cause
// ---------------------------------------------------------------------------

test('WEB-11: BackupValidationError preserves original failure as cause', () => {
  const rootCause = new Error('original commit failure');
  const wrapped = new BackupValidationError('恢复失败；临时数据未能确认清理', { cause: rootCause });
  assert.equal(wrapped.name, 'BackupValidationError');
  assert.equal(wrapped.cause, rootCause);
});
