import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright-core';

const ROOT = fileURLToPath(new URL('../..', import.meta.url));
const SERVER_ENTRY = path.join(ROOT, 'dist', 'server', 'entry.mjs');

const CORE_PAGES = [
  {
    name: 'home',
    path: '/',
    expectedLandmarks: ['header', 'main'],
  },
  {
    name: 'search',
    path: '/search',
    expectedLandmarks: ['header', 'main'],
    expectedFinalPathPrefix: '/searchResults',
  },
  {
    name: 'article',
    path: '/article',
    expectedLandmarks: ['header', 'main'],
  },
  {
    name: 'studio',
    path: '/studio',
    expectedLandmarks: ['header', 'main'],
  },
  {
    name: 'practice',
    path: '/practice',
    expectedLandmarks: ['header', 'main'],
  },
];

const CORE_API_CHECKS = [
  {
    name: 'api-health',
    path: '/api/health',
    validate(status, body) {
      if (status !== 200) {
        return `expected HTTP 200, got ${status}`;
      }
      if (!body || body.status !== 'alive') {
        return `expected JSON { status: "alive" }, got ${JSON.stringify(body)}`;
      }
      return null;
    },
  },
  {
    name: 'api-readiness',
    path: '/api/readiness',
    validate(status, body) {
      if (status !== 200 && status !== 503) {
        return `expected HTTP 200 or 503, got ${status}`;
      }
      if (!body || typeof body.status !== 'string' || body.status.length === 0) {
        return `expected JSON with non-empty string "status", got ${JSON.stringify(body)}`;
      }
      if (status === 200 && body.status !== 'ready') {
        return `HTTP 200 readiness response must report status="ready", got ${JSON.stringify(body.status)}`;
      }
      return null;
    },
  },
  {
    name: 'api-search',
    path: '/api/search?q=',
    validate(status, body) {
      if (status !== 200) {
        return `expected HTTP 200, got ${status}`;
      }
      if (!body || body.ok !== true || !Array.isArray(body.tabs)) {
        return `expected JSON { ok: true, tabs: [...] }, got ${JSON.stringify(body)}`;
      }
      return null;
    },
  },
];

function parseArgs(argv) {
  const options = {
    json: false,
    baseUrl: process.env.BASE_URL || process.env.MIMI_TEST_BASE_URL || '',
    timeoutMs: 30_000,
  };

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--json') {
      options.json = true;
    } else if (arg === '--base-url' && argv[i + 1]) {
      options.baseUrl = argv[++i];
    } else if (arg.startsWith('--base-url=')) {
      options.baseUrl = arg.slice('--base-url='.length);
    } else if (arg === '--timeout' && argv[i + 1]) {
      const parsed = Number(argv[++i]);
      if (Number.isFinite(parsed) && parsed > 0) options.timeoutMs = parsed;
    } else if (arg.startsWith('--timeout=')) {
      const parsed = Number(arg.slice('--timeout='.length));
      if (Number.isFinite(parsed) && parsed > 0) options.timeoutMs = parsed;
    } else if (arg === '--help' || arg === '-h') {
      console.log(
        [
          'Usage: node tests/e2e/core-paths.mjs [options]',
          '',
          'Options:',
          '  --base-url <url>  Target an already-running server (or set BASE_URL)',
          '  --timeout <ms>    Per-check navigation/startup timeout (default: 30000)',
          '  --json            Print structured JSON summary to stdout',
          '  -h, --help        Show this help message',
        ].join('\n'),
      );
      process.exit(0);
    }
  }

  options.baseUrl = options.baseUrl.replace(/\/+$/, '');
  return options;
}

function findInPath(binaryName) {
  const pathEnv = process.env.PATH || '';
  const dirs = pathEnv.split(path.delimiter).filter(Boolean);
  const extensions =
    process.platform === 'win32' ? ['', '.exe', '.cmd', '.bat'] : [''];

  for (const dir of dirs) {
    for (const ext of extensions) {
      const candidate = path.join(dir, `${binaryName}${ext}`);
      if (existsSync(candidate)) return candidate;
    }
  }
  return null;
}

function resolveBrowserExecutable() {
  const envCandidates = [
    process.env.CHROME_BIN,
    process.env.CHROME_PATH,
    process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
  ].filter(Boolean);

  for (const candidate of envCandidates) {
    if (existsSync(candidate)) {
      return { executablePath: candidate, source: 'env' };
    }
    throw new Error(`Configured browser binary does not exist: ${candidate}`);
  }

  const platformCandidates = [];
  if (process.platform === 'darwin') {
    platformCandidates.push(
      '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
      '/Applications/Google Chrome Canary.app/Contents/MacOS/Google Chrome Canary',
      '/Applications/Chromium.app/Contents/MacOS/Chromium',
      '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
      '/Applications/Brave Browser.app/Contents/MacOS/Brave Browser',
    );
  } else if (process.platform === 'linux') {
    platformCandidates.push(
      '/usr/bin/google-chrome',
      '/usr/bin/google-chrome-stable',
      '/usr/bin/chromium',
      '/usr/bin/chromium-browser',
      '/snap/bin/chromium',
    );
    for (const name of ['google-chrome', 'google-chrome-stable', 'chromium', 'chromium-browser']) {
      const found = findInPath(name);
      if (found) platformCandidates.push(found);
    }
  } else if (process.platform === 'win32') {
    const programFiles = process.env.PROGRAMFILES || 'C:\\Program Files';
    const programFilesX86 = process.env['PROGRAMFILES(X86)'] || 'C:\\Program Files (x86)';
    const localAppData = process.env.LOCALAPPDATA || '';
    platformCandidates.push(
      path.join(programFiles, 'Google', 'Chrome', 'Application', 'chrome.exe'),
      path.join(programFilesX86, 'Google', 'Chrome', 'Application', 'chrome.exe'),
      ...(localAppData ? [path.join(localAppData, 'Google', 'Chrome', 'Application', 'chrome.exe')] : []),
      path.join(programFiles, 'Microsoft', 'Edge', 'Application', 'msedge.exe'),
      path.join(programFilesX86, 'Microsoft', 'Edge', 'Application', 'msedge.exe'),
    );
  }

  for (const candidate of platformCandidates) {
    if (candidate && existsSync(candidate)) {
      return { executablePath: candidate, source: `system:${process.platform}` };
    }
  }

  try {
    const bundled = chromium.executablePath();
    if (bundled && existsSync(bundled)) {
      return { executablePath: bundled, source: 'playwright-bundled' };
    }
  } catch {
    // Fall through to let launch() report clearly if no browser is installed.
  }

  return { executablePath: undefined, source: 'playwright-default' };
}

function waitForServer(child, timeoutMs) {
  return new Promise((resolve, reject) => {
    let output = '';
    const timer = setTimeout(() => {
      reject(new Error(`Timed out after ${timeoutMs}ms waiting for server. Output:\n${output}`));
    }, timeoutMs);

    const onData = (chunk) => {
      output += String(chunk);
      const match = output.match(/Server listening on (http:\/\/[^\s]+)/);
      if (!match) return;
      clearTimeout(timer);
      resolve(match[1].replace(/\/+$/, ''));
    };

    child.stdout.on('data', onData);
    child.stderr.on('data', onData);
    child.once('error', (error) => {
      clearTimeout(timer);
      reject(error);
    });
    child.once('exit', (code, signal) => {
      clearTimeout(timer);
      reject(
        new Error(
          `Server exited before becoming ready (code=${code}, signal=${signal}). Output:\n${output}`,
        ),
      );
    });
  });
}

async function startLocalServer(timeoutMs) {
  if (!existsSync(SERVER_ENTRY)) {
    throw new Error(
      `Missing ${SERVER_ENTRY}. Run "npm run build" first or pass BASE_URL / --base-url.`,
    );
  }

  const child = spawn(process.execPath, [SERVER_ENTRY], {
    cwd: ROOT,
    env: {
      ...process.env,
      HOST: '127.0.0.1',
      PORT: '0',
      NODE_ENV: 'production',
      JWT_SECRET: process.env.JWT_SECRET || 'e2e-core-paths-local-only-not-a-production-secret',
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });

  try {
    const baseUrl = await waitForServer(child, timeoutMs);
    return { baseUrl, child };
  } catch (error) {
    await stopChildProcess(child);
    throw error;
  }
}

async function stopChildProcess(child) {
  if (!child || child.exitCode !== null || child.signalCode !== null) return;

  await new Promise((resolve) => {
    const forceKillTimer = setTimeout(() => {
      if (child.exitCode === null && child.signalCode === null) {
        child.kill('SIGKILL');
      }
      resolve();
    }, 5_000);

    child.once('exit', () => {
      clearTimeout(forceKillTimer);
      resolve();
    });

    child.kill('SIGTERM');
  });
}

/**
 * Known non-fatal browser console errors that stem from optional static assets
 * rather than application bugs:
 * 1. Implicit `/favicon.ico` 404 requested by Chromium even when `<link rel="icon" href="/favicon.svg">` is present.
 * 2. Optional offline media files under `/storage/` (e.g. score cover screenshots) when running without the full local storage corpus.
 */
function isExcludedOptionalAssetConsoleError(messageText, locationUrl) {
  const isHttp404 =
    messageText.includes('status of 404') || messageText.includes('404 (Not Found)');
  if (!isHttp404 || !locationUrl) return false;

  try {
    const parsed = new URL(locationUrl);
    if (parsed.pathname === '/favicon.ico') return true;
    if (parsed.pathname.startsWith('/storage/')) return true;
  } catch {
    if (locationUrl.endsWith('/favicon.ico') || locationUrl.includes('/storage/')) {
      return true;
    }
  }
  return false;
}

async function runApiCheck(baseUrl, check, timeoutMs) {
  const startedAt = Date.now();
  const url = `${baseUrl}${check.path}`;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);

  try {
    const response = await fetch(url, {
      headers: { accept: 'application/json' },
      signal: controller.signal,
    });
    const text = await response.text();
    let json = null;
    try {
      json = JSON.parse(text);
    } catch {
      return {
        name: check.name,
        kind: 'api',
        url,
        status: response.status,
        ok: false,
        durationMs: Date.now() - startedAt,
        errors: [`expected JSON response, got: ${text.slice(0, 200)}`],
      };
    }

    const validationError = check.validate(response.status, json);
    return {
      name: check.name,
      kind: 'api',
      url,
      status: response.status,
      ok: validationError === null,
      durationMs: Date.now() - startedAt,
      meta: {
        apiStatus: json?.status ?? null,
        source: json?.source ?? null,
        tabCount: Array.isArray(json?.tabs) ? json.tabs.length : null,
      },
      errors: validationError ? [validationError] : [],
    };
  } catch (error) {
    return {
      name: check.name,
      kind: 'api',
      url,
      status: null,
      ok: false,
      durationMs: Date.now() - startedAt,
      errors: [error instanceof Error ? error.message : String(error)],
    };
  } finally {
    clearTimeout(timer);
  }
}

async function runPageCheck(context, baseUrl, pageSpec, timeoutMs) {
  const startedAt = Date.now();
  const url = `${baseUrl}${pageSpec.path}`;
  const page = await context.newPage();
  const pageErrors = [];
  const consoleErrors = [];
  const excludedConsoleErrors = [];

  page.on('pageerror', (error) => {
    pageErrors.push(error instanceof Error ? error.message : String(error));
  });

  page.on('console', (message) => {
    if (message.type() !== 'error') return;
    const text = message.text();
    const locationUrl = message.location()?.url || '';
    if (isExcludedOptionalAssetConsoleError(text, locationUrl)) {
      excludedConsoleErrors.push(`${text}${locationUrl ? ` (${locationUrl})` : ''}`);
      return;
    }
    consoleErrors.push(`${text}${locationUrl ? ` (${locationUrl})` : ''}`);
  });

  try {
    const response = await page.goto(url, {
      waitUntil: 'domcontentloaded',
      timeout: timeoutMs,
    });

    // Allow client islands a brief window to hydrate and surface any runtime errors.
    await page.waitForLoadState('networkidle', { timeout: Math.min(timeoutMs, 5_000) }).catch(() => {});

    const status = response?.status() ?? null;
    const finalUrl = page.url();
    const finalPath = new URL(finalUrl).pathname;

    const inspection = await page.evaluate((landmarks) => {
      const title = (document.title || '').trim();
      const main = document.querySelector('main');
      const mainText = (main?.innerText || '').trim();
      const mainHtmlLength = (main?.innerHTML || '').trim().length;
      const missingLandmarks = landmarks.filter((selector) => !document.querySelector(selector));
      return {
        title,
        hasMain: Boolean(main),
        mainTextLength: mainText.length,
        mainHtmlLength,
        missingLandmarks,
      };
    }, pageSpec.expectedLandmarks);

    const errors = [];
    if (status === null || status < 200 || status >= 400) {
      errors.push(`expected HTTP status < 400, got ${status}`);
    }
    if (
      pageSpec.expectedFinalPathPrefix &&
      !finalPath.startsWith(pageSpec.expectedFinalPathPrefix)
    ) {
      errors.push(
        `expected final path to start with "${pageSpec.expectedFinalPathPrefix}", got "${finalPath}"`,
      );
    }
    if (!inspection.title) {
      errors.push('document title is empty');
    }
    if (inspection.missingLandmarks.length > 0) {
      errors.push(`missing expected landmarks: ${inspection.missingLandmarks.join(', ')}`);
    }
    if (!inspection.hasMain || (inspection.mainTextLength === 0 && inspection.mainHtmlLength === 0)) {
      errors.push('rendered <main> content is empty');
    }
    if (pageErrors.length > 0) {
      errors.push(`uncaught pageerror(s): ${pageErrors.join(' | ')}`);
    }
    if (consoleErrors.length > 0) {
      errors.push(`console.error(s): ${consoleErrors.join(' | ')}`);
    }

    return {
      name: pageSpec.name,
      kind: 'page',
      url,
      finalUrl,
      status,
      ok: errors.length === 0,
      durationMs: Date.now() - startedAt,
      title: inspection.title,
      mainTextLength: inspection.mainTextLength,
      pageErrors,
      consoleErrors,
      excludedConsoleErrors,
      errors,
    };
  } catch (error) {
    return {
      name: pageSpec.name,
      kind: 'page',
      url,
      finalUrl: page.url(),
      status: null,
      ok: false,
      durationMs: Date.now() - startedAt,
      pageErrors,
      consoleErrors,
      excludedConsoleErrors,
      errors: [error instanceof Error ? error.message : String(error)],
    };
  } finally {
    await page.close().catch(() => {});
  }
}

function printHumanSummary(summary) {
  console.log(
    `Core E2E (${summary.baseUrl}) via ${summary.browser.source}${summary.browser.executablePath ? ` [${summary.browser.executablePath}]` : ''}`,
  );
  for (const result of summary.results) {
    const badge = result.ok ? 'PASS' : 'FAIL';
    const statusText = result.status !== null ? `HTTP ${result.status}` : 'NO_STATUS';
    console.log(`  [${badge}] ${result.kind}:${result.name} (${statusText}, ${result.durationMs}ms)`);
    if (result.excludedConsoleErrors?.length) {
      console.log(`         excluded optional-asset 404s: ${result.excludedConsoleErrors.length}`);
    }
    for (const err of result.errors) {
      console.error(`         -> ${err}`);
    }
  }
  console.log(
    `Summary: ${summary.passed}/${summary.total} passed, ${summary.failed} failed (${summary.durationMs}ms).`,
  );
}

async function main() {
  const options = parseArgs(process.argv.slice(2));
  const runStartedAt = Date.now();

  let child = null;
  let browser = null;

  try {
    const browserInfo = resolveBrowserExecutable();
    const server = options.baseUrl
      ? { baseUrl: options.baseUrl, child: null, managed: false }
      : { ...(await startLocalServer(options.timeoutMs)), managed: true };
    child = server.child;

    browser = await chromium.launch({
      ...(browserInfo.executablePath ? { executablePath: browserInfo.executablePath } : {}),
      headless: true,
      args: ['--no-sandbox', '--disable-gpu'],
    });

    const context = await browser.newContext({
      viewport: { width: 1440, height: 900 },
    });
    await context.addInitScript(() => {
      try {
        sessionStorage.setItem('mimi_paper_intro_played', 'true');
      } catch {
        // Ignore restricted storage contexts.
      }
    });

    const results = [];
    for (const apiCheck of CORE_API_CHECKS) {
      results.push(await runApiCheck(server.baseUrl, apiCheck, options.timeoutMs));
    }
    for (const pageSpec of CORE_PAGES) {
      results.push(await runPageCheck(context, server.baseUrl, pageSpec, options.timeoutMs));
    }

    await context.close();

    const passed = results.filter((entry) => entry.ok).length;
    const failed = results.length - passed;
    const summary = {
      ok: failed === 0,
      baseUrl: server.baseUrl,
      serverManaged: server.managed,
      browser: {
        source: browserInfo.source,
        executablePath: browserInfo.executablePath || null,
      },
      total: results.length,
      passed,
      failed,
      durationMs: Date.now() - runStartedAt,
      results,
    };

    if (options.json) {
      console.log(JSON.stringify(summary, null, 2));
    } else {
      printHumanSummary(summary);
    }

    if (!summary.ok) {
      process.exitCode = 1;
    }
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    if (options.json) {
      console.log(
        JSON.stringify(
          {
            ok: false,
            error: message,
            durationMs: Date.now() - runStartedAt,
          },
          null,
          2,
        ),
      );
    } else {
      console.error(`Core E2E runner failed: ${message}`);
    }
    process.exitCode = 1;
  } finally {
    await browser?.close().catch(() => {});
    await stopChildProcess(child);
  }
}

await main();
