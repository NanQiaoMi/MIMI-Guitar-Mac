import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs/promises';
import path from 'node:path';

import {
  getOrCreateRequestId,
  jsonError,
  logApiError,
  isPrismaUniqueConstraintError,
  isDatabaseUnavailableError,
  constantTimeTokenEqual,
  REQUEST_ID_HEADER,
} from '../src/lib/server/observability.ts';
import {
  normalizeEmail,
  normalizePhone,
  normalizeAccount,
} from '../src/lib/server/account.ts';
import { isReadinessAuthorized } from '../src/lib/server/readiness.ts';
import { db } from '../src/lib/db.ts';
import { resetRateLimitBuckets } from '../src/lib/rateLimit.ts';
import { POST as loginPost } from '../src/pages/api/auth/login.ts';
import { POST as registerPost } from '../src/pages/api/auth/register.ts';
import { GET as readinessGet } from '../src/pages/api/readiness.ts';

function mockCookies() {
  const store = new Map();
  return {
    get(name) {
      const value = store.get(name);
      return value !== undefined ? { value } : undefined;
    },
    set(name, value) {
      store.set(name, value);
    },
    delete(name) {
      store.delete(name);
    },
  };
}

async function withMockedDbUser(mockUserDelegate, fn) {
  const descriptor = Object.getOwnPropertyDescriptor(db, 'user');
  const protoDescriptor = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(db), 'user');
  Object.defineProperty(db, 'user', {
    value: mockUserDelegate,
    configurable: true,
    writable: true,
  });
  try {
    return await fn();
  } finally {
    if (descriptor) {
      Object.defineProperty(db, 'user', descriptor);
    } else if (protoDescriptor) {
      delete db.user;
    }
  }
}

// ---------------------------------------------------------------------------
// QA-06 & WEB-07: Request ID, jsonError & Structured Error Logging
// ---------------------------------------------------------------------------

test('QA-06: getOrCreateRequestId honors sanitized incoming x-request-id and generates UUID otherwise', () => {
  const validReq = new Request('http://localhost/api/test', {
    headers: { 'x-request-id': 'req_abc-123.456:789' },
  });
  assert.equal(getOrCreateRequestId(validReq), 'req_abc-123.456:789');

  const missingReq = new Request('http://localhost/api/test');
  const generated = getOrCreateRequestId(missingReq);
  assert.match(generated, /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i);

  const unsafeReq = new Request('http://localhost/api/test', {
    headers: { 'x-request-id': 'bad id with spaces; <script>' },
  });
  const sanitizedFallback = getOrCreateRequestId(unsafeReq);
  assert.notEqual(sanitizedFallback, 'bad id with spaces; <script>');
  assert.match(sanitizedFallback, /^[0-9a-f-]{36}$/i);

  const oversizedReq = new Request('http://localhost/api/test', {
    headers: { 'x-request-id': 'a'.repeat(129) },
  });
  assert.match(getOrCreateRequestId(oversizedReq), /^[0-9a-f-]{36}$/i);
});

test('QA-06: jsonError returns structured JSON body and x-request-id header', async () => {
  const res = jsonError(409, '该账号已注册', {
    code: 'ACCOUNT_EXISTS',
    requestId: 'trace-409',
    headers: { 'cache-control': 'no-store' },
  });
  assert.equal(res.status, 409);
  assert.equal(res.headers.get(REQUEST_ID_HEADER), 'trace-409');
  assert.equal(res.headers.get('cache-control'), 'no-store');
  assert.match(res.headers.get('content-type') || '', /application\/json/);
  assert.deepEqual(await res.json(), {
    ok: false,
    error: '该账号已注册',
    code: 'ACCOUNT_EXISTS',
    requestId: 'trace-409',
  });

  const defaultCodeRes = jsonError(503, 'Service unavailable');
  assert.equal(defaultCodeRes.status, 503);
  const body = await defaultCodeRes.json();
  assert.equal(body.ok, false);
  assert.equal(body.code, 'SERVICE_UNAVAILABLE');
  assert.ok(body.requestId);
  assert.equal(defaultCodeRes.headers.get(REQUEST_ID_HEADER), body.requestId);
});

test('WEB-07: logApiError emits structured JSON and redacts sensitive fields', () => {
  const captured = [];
  const origError = console.error;
  console.error = (...args) => captured.push(args.join(' '));
  try {
    const err = Object.assign(new Error('connect ECONNREFUSED'), { code: 'P1001' });
    logApiError({
      route: '/api/auth/login',
      requestId: 'req-log-1',
      error: err,
      meta: {
        accountKind: 'email',
        password: 'super-secret-password',
        nested: { apiToken: 'tok_123', safeField: 'ok' },
      },
    });
  } finally {
    console.error = origError;
  }

  assert.equal(captured.length, 1);
  const parsed = JSON.parse(captured[0]);
  assert.equal(parsed.level, 'error');
  assert.equal(parsed.route, '/api/auth/login');
  assert.equal(parsed.requestId, 'req-log-1');
  assert.equal(parsed.error.code, 'P1001');
  assert.equal(parsed.meta.accountKind, 'email');
  assert.equal(parsed.meta.password, '[REDACTED]');
  assert.equal(parsed.meta.nested.apiToken, '[REDACTED]');
  assert.equal(parsed.meta.nested.safeField, 'ok');
  assert.equal(captured[0].includes('super-secret-password'), false);
  assert.equal(captured[0].includes('tok_123'), false);
});

// ---------------------------------------------------------------------------
// WEB-08: Account Normalization & P2002 Conflict + DB Error Handling
// ---------------------------------------------------------------------------

test('WEB-08: normalizeEmail, normalizePhone, and normalizeAccount normalize consistently', () => {
  assert.equal(normalizeEmail('  Guitar.Player@Example.COM  '), 'guitar.player@example.com');
  assert.equal(normalizePhone(' 138-0013 8000 '), '13800138000');
  assert.equal(normalizePhone(' +86 138-0013-8000 '), '+8613800138000');

  assert.deepEqual(normalizeAccount('  Alice@Example.COM '), {
    kind: 'email',
    value: 'alice@example.com',
  });
  assert.deepEqual(normalizeAccount(' 139-1234 5678 '), {
    kind: 'phone',
    value: '13912345678',
  });
});

test('WEB-08: register normalizes email/phone and maps Prisma P2002 race condition to 409 JSON', async () => {
  assert.equal(isPrismaUniqueConstraintError({ code: 'P2002' }), true);
  assert.equal(isPrismaUniqueConstraintError({ code: 'P2025' }), false);

  resetRateLimitBuckets();
  const seenLookups = [];
  const seenCreates = [];

  await withMockedDbUser(
    {
      async findUnique(args) {
        seenLookups.push(args.where);
        return null;
      },
      async create(args) {
        seenCreates.push(args.data);
        const err = new Error('Unique constraint failed');
        err.code = 'P2002';
        throw err;
      },
    },
    async () => {
      const emailRes = await registerPost({
        request: new Request('http://localhost/api/auth/register', {
          method: 'POST',
          headers: {
            'content-type': 'application/json',
            'x-request-id': 'reg-race-email',
          },
          body: JSON.stringify({
            account: '  MixedCase@Example.COM  ',
            password: 'valid-password-123',
            nickname: 'Player',
          }),
        }),
        cookies: mockCookies(),
        clientAddress: '10.0.0.1',
      });

      assert.equal(emailRes.status, 409);
      assert.equal(emailRes.headers.get(REQUEST_ID_HEADER), 'reg-race-email');
      const emailBody = await emailRes.json();
      assert.equal(emailBody.ok, false);
      assert.equal(emailBody.code, 'ACCOUNT_EXISTS');
      assert.equal(emailBody.requestId, 'reg-race-email');
      assert.deepEqual(seenLookups[0], { email: 'mixedcase@example.com' });
      assert.equal(seenCreates[0].email, 'mixedcase@example.com');

      const phoneRes = await registerPost({
        request: new Request('http://localhost/api/auth/register', {
          method: 'POST',
          headers: {
            'content-type': 'application/json',
            'x-request-id': 'reg-race-phone',
          },
          body: JSON.stringify({
            account: ' 138-0013 8000 ',
            password: 'valid-password-123',
          }),
        }),
        cookies: mockCookies(),
        clientAddress: '10.0.0.2',
      });

      assert.equal(phoneRes.status, 409);
      assert.equal(phoneRes.headers.get(REQUEST_ID_HEADER), 'reg-race-phone');
      assert.deepEqual(seenLookups[1], { phone: '13800138000' });
      assert.equal(seenCreates[1].phone, '13800138000');
    },
  );
});

test('WEB-07 & WEB-08: login normalizes lookup and wraps DB/unexpected errors into 503/500 JSON', async () => {
  assert.equal(isDatabaseUnavailableError({ code: 'P1001' }), true);
  assert.equal(isDatabaseUnavailableError({ name: 'PrismaClientInitializationError' }), true);
  assert.equal(isDatabaseUnavailableError(new Error('boom')), false);

  resetRateLimitBuckets();
  const seenWhere = [];
  const origError = console.error;
  const logged = [];
  console.error = (...args) => logged.push(args.join(' '));

  try {
    await withMockedDbUser(
      {
        async findUnique(args) {
          seenWhere.push(args.where);
          if (args.where.email) {
            const err = new Error('Can not reach database server');
            err.code = 'P1001';
            throw err;
          }
          throw new Error('unexpected runtime failure');
        },
      },
      async () => {
        const dbDownRes = await loginPost({
          request: new Request('http://localhost/api/auth/login', {
            method: 'POST',
            headers: {
              'content-type': 'application/json',
              'x-request-id': 'login-db-down',
            },
            body: JSON.stringify({
              account: '  User@Example.COM ',
              password: 'my-secret-password',
            }),
          }),
          cookies: mockCookies(),
          clientAddress: '10.0.0.3',
        });

        assert.equal(dbDownRes.status, 503);
        assert.equal(dbDownRes.headers.get(REQUEST_ID_HEADER), 'login-db-down');
        const dbDownBody = await dbDownRes.json();
        assert.equal(dbDownBody.ok, false);
        assert.equal(dbDownBody.code, 'DATABASE_UNAVAILABLE');
        assert.equal(dbDownBody.requestId, 'login-db-down');
        assert.deepEqual(seenWhere[0], { email: 'user@example.com' });

        const unexpectedRes = await loginPost({
          request: new Request('http://localhost/api/auth/login', {
            method: 'POST',
            headers: {
              'content-type': 'application/json',
              'x-request-id': 'login-500',
            },
            body: JSON.stringify({
              account: ' 138-0013 8000 ',
              password: 'my-secret-password',
            }),
          }),
          cookies: mockCookies(),
          clientAddress: '10.0.0.4',
        });

        assert.equal(unexpectedRes.status, 500);
        assert.equal(unexpectedRes.headers.get(REQUEST_ID_HEADER), 'login-500');
        const unexpectedBody = await unexpectedRes.json();
        assert.equal(unexpectedBody.ok, false);
        assert.equal(unexpectedBody.code, 'INTERNAL_ERROR');
        assert.deepEqual(seenWhere[1], { phone: '13800138000' });
      },
    );
  } finally {
    console.error = origError;
  }

  assert.equal(logged.length, 2);
  for (const line of logged) {
    assert.equal(line.includes('my-secret-password'), false);
    const parsed = JSON.parse(line);
    assert.equal(parsed.route, '/api/auth/login');
  }
});

// ---------------------------------------------------------------------------
// WEB-10: Optional READINESS_TOKEN Access Guard
// ---------------------------------------------------------------------------

test('WEB-10: READINESS_TOKEN guard is open when unset, rejects invalid/missing with 401, and accepts valid tokens', async () => {
  assert.equal(constantTimeTokenEqual('secret-token', 'secret-token'), true);
  assert.equal(constantTimeTokenEqual('secret-token', 'wrong-token'), false);
  assert.equal(constantTimeTokenEqual('short', 'much-longer-token'), false);

  const openReq = new Request('http://localhost/api/readiness');
  assert.equal(isReadinessAuthorized(openReq, {}), true);
  assert.equal(isReadinessAuthorized(openReq, { READINESS_TOKEN: '   ' }), true);

  const protectedEnv = { READINESS_TOKEN: 'mimi-readiness-secret-42' };
  assert.equal(isReadinessAuthorized(openReq, protectedEnv), false);
  assert.equal(
    isReadinessAuthorized(
      new Request('http://localhost/api/readiness', {
        headers: { authorization: 'Bearer wrong-token' },
      }),
      protectedEnv,
    ),
    false,
  );
  assert.equal(
    isReadinessAuthorized(
      new Request('http://localhost/api/readiness', {
        headers: { authorization: 'Bearer mimi-readiness-secret-42' },
      }),
      protectedEnv,
    ),
    true,
  );
  assert.equal(
    isReadinessAuthorized(
      new Request('http://localhost/api/readiness', {
        headers: { 'x-readiness-token': 'mimi-readiness-secret-42' },
      }),
      protectedEnv,
    ),
    true,
  );

  // Test the actual readiness API route handler
  const prevToken = process.env.READINESS_TOKEN;
  try {
    // 1. Protected mode: missing/wrong token -> 401 JSON with x-request-id
    process.env.READINESS_TOKEN = 'mimi-readiness-secret-42';

    const missingRes = await readinessGet({
      request: new Request('http://localhost/api/readiness', {
        headers: { 'x-request-id': 'ready-401-missing' },
      }),
    });
    assert.equal(missingRes.status, 401);
    assert.equal(missingRes.headers.get(REQUEST_ID_HEADER), 'ready-401-missing');
    assert.equal(missingRes.headers.get('cache-control'), 'no-store');
    const missingBody = await missingRes.json();
    assert.equal(missingBody.ok, false);
    assert.equal(missingBody.code, 'UNAUTHORIZED');
    assert.equal(missingBody.requestId, 'ready-401-missing');

    const wrongRes = await readinessGet({
      request: new Request('http://localhost/api/readiness', {
        headers: {
          'x-request-id': 'ready-401-wrong',
          'x-readiness-token': 'nope',
        },
      }),
    });
    assert.equal(wrongRes.status, 401);
    assert.equal(wrongRes.headers.get(REQUEST_ID_HEADER), 'ready-401-wrong');

    // 2. Protected mode: valid Bearer token -> passes auth (200 or 503 depending on local DB)
    const validBearerRes = await readinessGet({
      request: new Request('http://localhost/api/readiness', {
        headers: {
          'x-request-id': 'ready-ok-bearer',
          authorization: 'Bearer mimi-readiness-secret-42',
        },
      }),
    });
    assert.ok(
      validBearerRes.status === 200 || validBearerRes.status === 503,
      `Expected 200 or 503, got ${validBearerRes.status}`,
    );
    assert.equal(validBearerRes.headers.get(REQUEST_ID_HEADER), 'ready-ok-bearer');

    // 3. Protected mode: valid x-readiness-token -> passes auth (200 or 503)
    const validHeaderRes = await readinessGet({
      request: new Request('http://localhost/api/readiness', {
        headers: {
          'x-request-id': 'ready-ok-header',
          'x-readiness-token': 'mimi-readiness-secret-42',
        },
      }),
    });
    assert.ok(
      validHeaderRes.status === 200 || validHeaderRes.status === 503,
      `Expected 200 or 503, got ${validHeaderRes.status}`,
    );
    assert.equal(validHeaderRes.headers.get(REQUEST_ID_HEADER), 'ready-ok-header');

    // 4. Open mode: unset READINESS_TOKEN -> passes auth (200 or 503) and attaches x-request-id
    delete process.env.READINESS_TOKEN;
    const openRes = await readinessGet({
      request: new Request('http://localhost/api/readiness', {
        headers: { 'x-request-id': 'ready-open' },
      }),
    });
    assert.ok(
      openRes.status === 200 || openRes.status === 503,
      `Expected 200 or 503, got ${openRes.status}`,
    );
    assert.equal(openRes.headers.get(REQUEST_ID_HEADER), 'ready-open');
  } finally {
    if (prevToken === undefined) delete process.env.READINESS_TOKEN;
    else process.env.READINESS_TOKEN = prevToken;
  }
});

// ---------------------------------------------------------------------------
// QA-05: Deploy Script Healthcheck Hardening
// ---------------------------------------------------------------------------

test('QA-05: tools/deploy-dist-safely.mjs passes syntax check and probes /api/health, /api/readiness, and /', async () => {
  const scriptPath = path.resolve(process.cwd(), 'tools', 'deploy-dist-safely.mjs');
  execFileSync(process.execPath, ['--check', scriptPath], { stdio: 'pipe' });

  const source = await fs.readFile(scriptPath, 'utf8');
  assert.ok(source.includes('http://127.0.0.1:4321/api/health'), 'deploy script must probe /api/health');
  assert.ok(source.includes('http://127.0.0.1:4321/api/readiness'), 'deploy script must probe /api/readiness');
  assert.ok(source.includes('http://127.0.0.1:4321/'), 'deploy script must probe /');
  assert.ok(source.includes('READINESS_TOKEN'), 'deploy script must honor READINESS_TOKEN');
});
