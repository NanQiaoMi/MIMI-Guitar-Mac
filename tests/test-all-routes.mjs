import { existsSync, mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { chromium } from 'playwright-core';

const BASE_URL = (process.env.BASE_URL ?? 'http://localhost:4321').replace(/\/+$/, '');
const SCREENSHOT_PATH = process.env.ROUTE_TEST_SCREENSHOT ?? 'tests/evidence/score-player-route-check.png';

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

async function lookupTabs(category, limit = 5) {
  const resp = await fetch(`${BASE_URL}/api/search?category=${encodeURIComponent(category)}&limit=${limit}`);
  if (!resp.ok) {
    throw new Error(`Failed to query /api/search for ${category}: HTTP ${resp.status}`);
  }
  const payload = await resp.json();
  if (!payload?.ok || !Array.isArray(payload.tabs)) {
    throw new Error(`Unexpected /api/search payload for ${category}: ${JSON.stringify(payload)}`);
  }
  return payload.tabs;
}

async function resolveTargetTabs() {
  const envGuitarIds = (process.env.TEST_GUITAR_TAB_IDS || process.env.TEST_GUITAR_TAB_ID || '')
    .split(',')
    .map((value) => value.trim())
    .filter(Boolean);
  const envUkuleleId = (process.env.TEST_UKULELE_TAB_ID || '').trim();

  const guitarTabs = envGuitarIds.length > 0
    ? envGuitarIds.map((id) => ({ id, title: id }))
    : (await lookupTabs('guitar', 5)).slice(0, 2);

  const ukuleleTabs = envUkuleleId
    ? [{ id: envUkuleleId, title: envUkuleleId }]
    : (await lookupTabs('ukulele', 5)).slice(0, 1);

  if (guitarTabs.length === 0) {
    throw new Error('No guitar tabs found via /api/search and TEST_GUITAR_TAB_ID(S) not set');
  }
  if (ukuleleTabs.length === 0) {
    throw new Error('No ukulele tabs found via /api/search and TEST_UKULELE_TAB_ID not set');
  }

  return { guitarTabs, ukuleleTab: ukuleleTabs[0] };
}

async function test() {
  const executablePath = resolveChromeExecutable();
  const launchOptions = {
    headless: true,
    args: ['--no-sandbox', '--disable-gpu'],
    ...(executablePath ? { executablePath } : {}),
  };

  const { guitarTabs, ukuleleTab } = await resolveTargetTabs();

  let browser;
  try {
    browser = await chromium.launch(launchOptions);
  } catch (error) {
    throw new Error(
      `Failed to launch Chromium (${error instanceof Error ? error.message : String(error)}). Set CHROME_BIN to a valid Chrome/Chromium binary.`,
    );
  }

  try {
    const context = await browser.newContext({ viewport: { width: 1440, height: 900 } });
    const page = await context.newPage();

    const pageErrors = [];
    page.on('pageerror', (err) => pageErrors.push(String(err)));

    await page.addInitScript(() => {
      sessionStorage.setItem('mimi_paper_intro_played', 'true');
    });

    const routes = [
      { url: `${BASE_URL}/`, name: 'Homepage' },
      { url: `${BASE_URL}/tabs`, name: 'Tabs List' },
      { url: `${BASE_URL}/ukulele`, name: 'Ukulele List' },
      ...guitarTabs.map((tab) => ({
        url: `${BASE_URL}/tabs/${encodeURIComponent(tab.id)}`,
        name: `Score Player (Guitar) - ${tab.title ?? tab.id}`,
      })),
      {
        url: `${BASE_URL}/ukulele/${encodeURIComponent(ukuleleTab.id)}`,
        name: `Score Player (Ukulele) - ${ukuleleTab.title ?? ukuleleTab.id}`,
      },
      { url: `${BASE_URL}/article`, name: 'Article List' },
      { url: `${BASE_URL}/searchResults?searchValue=${encodeURIComponent('周杰伦')}`, name: 'Search Results' },
    ];

    for (const r of routes) {
      console.log(`Testing: ${r.name} (${r.url})...`);
      const resp = await page.goto(r.url, { waitUntil: 'domcontentloaded', timeout: 15000 });
      console.log(`  Status: ${resp?.status()}`);
      if (resp?.status() !== 200) {
        throw new Error(`Failed route ${r.url} with status ${resp?.status()}`);
      }
    }

    const primaryGuitar = guitarTabs[0];
    const playerUrl = `${BASE_URL}/tabs/${encodeURIComponent(primaryGuitar.id)}`;
    console.log(`\nVerifying ScorePlayer rendering on ${playerUrl}...`);
    const playerResp = await page.goto(playerUrl, { waitUntil: 'domcontentloaded', timeout: 30000 });
    if (playerResp?.status() !== 200) {
      throw new Error(`Score player returned status ${playerResp?.status()}`);
    }
    await page.waitForTimeout(2000);

    const pageText = await page.evaluate(() => document.body.innerText);
    const has404Error = pageText.includes('HTTP 404') || pageText.includes('加载失败');
    console.log('Has 404 or load error on score page:', has404Error);
    if (has404Error) {
      throw new Error(`Score player page reported load/404 error on ${playerUrl}`);
    }

    mkdirSync(dirname(SCREENSHOT_PATH), { recursive: true });
    await page.screenshot({ path: SCREENSHOT_PATH, fullPage: false });
    console.log(`✓ Screenshot saved: ${SCREENSHOT_PATH}`);

    const apiResp = await fetch(`${BASE_URL}/api/search?q=${encodeURIComponent('晴天')}`);
    if (!apiResp.ok) {
      throw new Error(`API /api/search failed with HTTP ${apiResp.status}`);
    }
    const apiJson = await apiResp.json();
    console.log('API /api/search?q=晴天 result ok:', apiJson.ok, 'count:', apiJson.tabs?.length);
    if (!apiJson.ok || !Array.isArray(apiJson.tabs)) {
      throw new Error(`API /api/search returned invalid response: ${JSON.stringify(apiJson)}`);
    }

    if (pageErrors.length > 0) {
      throw new Error(`Uncaught page errors detected:\n${pageErrors.join('\n')}`);
    }

    console.log('\n✅ ALL ROUTES & SCORE PLAYERS TESTED SUCCESSFULLY!');
  } finally {
    await browser.close();
  }
}

test().catch((e) => {
  console.error('Route test failed:', e instanceof Error ? e.message : String(e));
  process.exit(1);
});
