import { existsSync } from 'node:fs';
import { chromium } from 'playwright-core';

const BASE_URL = (process.env.BASE_URL ?? 'http://localhost:4321').replace(/\/+$/, '');

function resolveChromeExecutable() {
  const configured = process.env.CHROME_BIN || process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH;
  if (configured) {
    if (!existsSync(configured)) {
      throw new Error(`Configured CHROME_BIN does not exist: ${configured}`);
    }
    return configured;
  }

  const candidates = process.platform === 'darwin'
    ? [
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
        '/Applications/Chromium.app/Contents/MacOS/Chromium',
        '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
      ]
    : process.platform === 'win32'
      ? [
          process.env.PROGRAMFILES && `${process.env.PROGRAMFILES}\\Google\\Chrome\\Application\\chrome.exe`,
          process.env['PROGRAMFILES(X86)'] && `${process.env['PROGRAMFILES(X86)']}\\Google\\Chrome\\Application\\chrome.exe`,
          process.env.LOCALAPPDATA && `${process.env.LOCALAPPDATA}\\Google\\Chrome\\Application\\chrome.exe`,
        ].filter(Boolean)
      : [
          '/usr/bin/google-chrome',
          '/usr/bin/google-chrome-stable',
          '/usr/bin/chromium',
          '/usr/bin/chromium-browser',
        ];

  return candidates.find((candidate) => existsSync(candidate));
}

async function discoverTabId(category, envKey) {
  const override = (process.env[envKey] || '').trim();
  if (override) return override;

  const resp = await fetch(`${BASE_URL}/api/search?category=${encodeURIComponent(category)}&limit=5`);
  if (!resp.ok) {
    throw new Error(`Failed to query /api/search for ${category}: HTTP ${resp.status}`);
  }
  const payload = await resp.json();
  if (!payload?.ok || !Array.isArray(payload.tabs) || payload.tabs.length === 0) {
    throw new Error(`No ${category} tab available from /api/search and ${envKey} is not set`);
  }
  const preferred = payload.tabs.find((tab) => tab?.scoreUrl) ?? payload.tabs[0];
  return preferred.id;
}

async function main() {
  const executablePath = resolveChromeExecutable();
  const guitarId = await discoverTabId('guitar', 'SMOKE_GUITAR_TAB_ID');
  const ukuleleId = await discoverTabId('ukulele', 'SMOKE_UKULELE_TAB_ID');

  const targets = [
    { url: `${BASE_URL}/`, expectScore: false },
    { url: `${BASE_URL}/tabs/${encodeURIComponent(guitarId)}`, expectScore: true },
    { url: `${BASE_URL}/ukulele/${encodeURIComponent(ukuleleId)}`, expectScore: true },
  ];

  let browser;
  try {
    browser = await chromium.launch({
      headless: true,
      args: ['--no-sandbox', '--disable-gpu'],
      ...(executablePath ? { executablePath } : {}),
    });
  } catch (error) {
    throw new Error(
      `Failed to launch Chromium (${error instanceof Error ? error.message : String(error)}). Set CHROME_BIN to a valid Chrome/Chromium binary.`,
    );
  }

  const results = [];
  const failures = [];
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
    for (const target of targets) {
      const consoleErrors = [];
      const pageErrors = [];
      const onConsole = (m) => { if (m.type() === 'error') consoleErrors.push(m.text()); };
      const onErr = (e) => pageErrors.push(String(e));
      page.on('console', onConsole);
      page.on('pageerror', onErr);
      try {
        const resp = await page.goto(target.url, { waitUntil: 'domcontentloaded', timeout: 30000 });
        await page.waitForTimeout(2000);
        const status = resp?.status() ?? 0;
        const svg = await page.locator('#score-scroll svg').count().catch(() => 0);
        results.push({ url: target.url, status, svg, consoleErrors, pageErrors });

        if (status !== 200) {
          failures.push(`${target.url}: expected HTTP 200, got ${status}`);
        }
        if (pageErrors.length > 0) {
          failures.push(`${target.url}: page errors (${pageErrors.join('; ')})`);
        }
        if (consoleErrors.length > 0) {
          failures.push(`${target.url}: console errors (${consoleErrors.join('; ')})`);
        }
      } finally {
        page.removeListener('console', onConsole);
        page.removeListener('pageerror', onErr);
      }
    }
  } finally {
    await browser.close();
  }

  console.log('SMOKE:', JSON.stringify(results, null, 2));
  if (failures.length > 0) {
    console.error('Smoke test failed:\n' + failures.map((line) => `  - ${line}`).join('\n'));
    process.exit(1);
  }
}

main().catch((error) => {
  console.error('Smoke test failed:', error instanceof Error ? error.message : String(error));
  process.exit(1);
});
