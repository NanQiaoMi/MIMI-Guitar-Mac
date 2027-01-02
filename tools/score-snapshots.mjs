#!/usr/bin/env node
// 谱面逐像素比对：改动网页界面前后各截一次，证明乐谱画面和导出结果没有变化。
//
//   npm run build && node tools/score-snapshots.mjs capture dist <输出目录>
//   node tools/score-snapshots.mjs compare <改动前目录> <改动后目录>
//
// 曲谱与 Mac 端 score-snapshot 使用的相同；全程使用后台浏览器，不需要数据库，也不播放声音。
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright-core';
import { parseGpToIbe } from '../src/lib/gpUpload.ts';
import { installNodeAr } from '../src/lib/ar.node.ts';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const CHROME = process.env.CHROME_PATH ?? [
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/usr/bin/google-chrome',
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
].find((file) => fs.existsSync(file));

const sha256 = (data) => createHash('sha256').update(data).digest('hex');

/** 内置演示曲目的编号，实际返回的是固定的测试曲谱。 */
const SCORES = { '1sdc49P3eKm': 'qingtian', '1sdixfUd4Vc': 'canon', '1sdiivPR3YW': 'chords' };
// 谱面只画视口附近的部分，所以直接用很高的视口，截图时不再改变它。
const MAX_IMAGE_HEIGHT = 3600;
const VIEWPORTS = { desktop: { width: 1280, height: 5000 }, phone: { width: 390, height: 5000 } };

// 只比对乐谱本身：固定纸张以外的背景，去掉圆角，隐藏叠在谱面上的工具栏。
const CAPTURE_CSS = `
  body, body::before { background: #fbfaf6 !important; }
  /* 和弦文本谱以前是透明的，直接透出页面的纸色。 */
  .xhe-viewer { background: #fbfaf6 !important; }
  .motion-ambient, .site-header, body > astro-island > .pointer-events-none.fixed { display: none !important; }
  .score-player-card > .pointer-events-none { display: none !important; }
  #score-scroll, #studio-score-scroll, .score-svg-viewport { border-radius: 0 !important; }
  #studio-score-scroll > * { border-radius: 0 !important; }
  #studio-score-scroll > .sticky { visibility: hidden !important; }
  #score-scroll { max-height: none !important; }
  body:has(.snapshot-target) :not(.snapshot-target, .snapshot-target *, :has(.snapshot-target)) { visibility: hidden !important; }
`;

async function startServer(dist) {
  const child = spawn(process.execPath, [path.resolve(dist, 'server/entry.mjs')], {
    cwd: ROOT,
    env: { ...process.env, HOST: '127.0.0.1', PORT: '0', NODE_ENV: 'production', JWT_SECRET: 'score-snapshot-only', DATABASE_URL: 'postgresql://none:none@127.0.0.1:9/none' },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  const url = await new Promise((resolve, reject) => {
    let output = '';
    const onData = (chunk) => {
      output += chunk;
      const match = output.match(/http:\/\/127\.0\.0\.1:\d+/);
      if (match) resolve(match[0]);
    };
    child.stdout.on('data', onData);
    child.stderr.on('data', onData);
    child.once('exit', (code) => reject(new Error(`服务没有启动（${code}）：${output}`)));
    setTimeout(() => reject(new Error(`服务启动超时：${output}`)), 30_000).unref();
  });
  return { url, stop: () => child.kill() };
}

function loadScoreFiles() {
  installNodeAr();
  const fixture = (name) => new Uint8Array(fs.readFileSync(path.join(ROOT, 'tests/fixtures', name)));
  return {
    qingtian: Buffer.from(fixture('qingtian.ibe')),
    canon: Buffer.from(parseGpToIbe(fixture('canon.gp5')).ibe),
    chords: Buffer.from(parseGpToIbe(fixture('chords.gp5')).ibe),
  };
}

async function newPage(browser, viewport, files) {
  const context = await browser.newContext({ viewport, deviceScaleFactor: 2, reducedMotion: 'reduce', colorScheme: 'light', acceptDownloads: true });
  await context.route('**/storage/scores/*', (route) => {
    const name = SCORES[path.basename(new URL(route.request().url()).pathname, '.ibe')];
    return name ? route.fulfill({ body: files[name], contentType: 'application/octet-stream' }) : route.fulfill({ status: 404 });
  });
  const page = await context.newPage();
  // 排版引擎一创建就会测量文字宽度，字体没到就按替代字体测。先等字体再放行谱面组件，结果才可重复。
  await page.route(/\/_astro\/(ScorePlayer|VectorManuscriptRoll|ScoreStudioApp|XheScoreViewer)\.[^/]*\.js/, async (route) => {
    await page.waitForFunction(() => document.readyState !== 'loading' && document.fonts.size > 0);
    await page.evaluate(() => Promise.all([...document.fonts].filter((face) => /alphaTab|Bravura|Cascadia|方正|Fraunces/.test(face.family)).map((face) => face.load())));
    await route.continue();
  });
  return page;
}

/** 等谱面的 SVG 全部画完、数量和高度连续 1.5 秒不再变化。 */
async function settle(page, selector) {
  await page.addStyleTag({ content: CAPTURE_CSS });
  await page.waitForFunction((target) => {
    const root = document.querySelector(target);
    const size = root ? `${root.querySelectorAll('svg *').length}/${root.scrollHeight}` : '';
    const ready = root?.querySelector('svg text');
    if (!ready || window.__snapSize !== size) { window.__snapSize = size; window.__snapSince = Date.now(); return false; }
    return Date.now() - window.__snapSince > 1500;
  }, selector, { timeout: 45_000, polling: 100 });
  await page.evaluate(() => document.fonts.ready);
}

async function capture(dist, out) {
  fs.mkdirSync(out, { recursive: true });
  fs.rmSync(path.join(out, 'snapshots.json'), { force: true });
  const files = loadScoreFiles();
  const server = await startServer(dist);
  const browser = await chromium.launch({ executablePath: CHROME, headless: true, args: ['--mute-audio', '--disable-gpu', '--force-color-profile=srgb', '--disable-partial-raster', '--num-raster-threads=1'] });
  const result = {};
  const shoot = async (page, selector, name) => {
    // 浏览器一次最多画 16384 像素高，所以图片只截开头；其余部分靠完整的 SVG 内容和总尺寸核对。
    // 上方内容的高度带小数时，文字会落在不同的像素上。把谱面单独放到左上角再截，只比较它自己。
    await page.locator(selector).first().evaluate((element) => {
      const { width } = element.getBoundingClientRect();
      element.classList.add('snapshot-target');
      Object.assign(element.style, { position: 'fixed', top: '0', left: '0', width: `${width}px`, margin: '0', zIndex: '9999' });
      const { top, left } = element.getBoundingClientRect();
      Object.assign(element.style, { top: `${-top}px`, left: `${-left}px` });
    });
    await settle(page, selector);
    const { clip, size, markup } = await page.locator(selector).first().evaluate((element, limit) => {
      const box = element.getBoundingClientRect();
      const svgs = [...element.querySelectorAll('svg')];
      return {
        clip: { x: Math.round(box.x), y: Math.round(box.y), width: Math.round(box.width), height: Math.min(limit, Math.round(box.height)) },
        size: `${box.width}x${box.height}`,
        markup: svgs.map((svg) => { const at = svg.getBoundingClientRect(); return `${at.x - box.x},${at.y - box.y},${at.width},${at.height}${svg.outerHTML}`; }).join('\n'),
      };
    }, MAX_IMAGE_HEIGHT);
    const image = await page.screenshot({ clip, animations: 'disabled', caret: 'hide', timeout: 60_000 });
    fs.writeFileSync(path.join(out, `${name}-layout.txt`), `${size}\n${markup}`);
    result[`${name}-layout`] = sha256(size + markup);
    console.log(`${name}  ${size}`);
    fs.writeFileSync(path.join(out, `${name}.png`), image);
    result[name] = sha256(image);
  };

  // 播放器和手稿画卷共用可变的字体设置，同时排版时个别小字会随先后顺序差 1 号；分开截才可重复。
  const without = (page, component) => page.route(new RegExp(`/_astro/${component}\\.[^/]*\\.js`), (route) => route.abort());

  const player = (id, view) => async () => {
    const page = await newPage(browser, VIEWPORTS[view], files);
    await without(page, 'VectorManuscriptRoll');
    const name = `${SCORES[id]}-${view}`;
    await page.goto(`${server.url}/tabs/${id}`);
    await settle(page, '#score-scroll');
    await shoot(page, '#score-scroll', name);
    if (name === 'qingtian-desktop') {
      result['playback-styles'] = sha256(await playbackStyles(page, out));
      Object.assign(result, await exports(page, out));
    }
    await page.context().close();
  };

  const manuscript = async () => {
    const page = await newPage(browser, VIEWPORTS.desktop, files);
    await without(page, 'ScorePlayer');
    await page.goto(`${server.url}/tabs/1sdc49P3eKm`);
    await settle(page, '.vector-gallery-roll');
    await shoot(page, '.vector-gallery-roll .score-svg-viewport', 'qingtian-manuscript');
    await page.context().close();
  };

  // 演示曲目里没有和弦文本谱：借用曲谱页，把播放器换成文本谱组件。
  const chordText = (view) => async () => {
    const page = await newPage(browser, VIEWPORTS[view], files);
    await page.route('**/score-snapshot.xhe', (route) => route.fulfill({ path: path.join(ROOT, 'native-macos/tools/perf/scores/chord-text.xhe') }));
    const assets = path.join(dist, 'client/_astro');
    const viewer = fs.readdirSync(assets).find((file) => /^XheScoreViewer\..*\.js$/.test(file));
    if (!viewer) throw new Error('构建结果里没有 XheScoreViewer。');
    // 页面上没有其他 client:only 组件时，Astro 不会附带这段加载代码。
    const onlyDirective = '<script>(self.Astro||(self.Astro={})).only=async(load)=>{await(await load())()};dispatchEvent(new Event("astro:only"))</script>';
    await page.route('**/tabs/1sdc49P3eKm', async (route) => {
      const html = await (await route.fetch()).text();
      const start = html.search(/<astro-island[^>]*ScorePlayer\./);
      const end = html.indexOf('</astro-island>', start);
      const tag = html.slice(start, html.indexOf('>', start) + 1)
        .replace(/component-url="[^"]*"/, `component-url="/_astro/${viewer}"`)
        .replace(/props="[^"]*"/, 'props="{&quot;xheUrl&quot;:[0,&quot;/score-snapshot.xhe&quot;],&quot;title&quot;:[0,&quot;测试文本谱&quot;]}"')
        .replace(/client="load"/, 'client="only"');
      return route.fulfill({ contentType: 'text/html; charset=utf-8', body: html.slice(0, start) + onlyDirective + tag + html.slice(end) });
    });
    await without(page, 'VectorManuscriptRoll');
    await page.goto(`${server.url}/tabs/1sdc49P3eKm`);
    await settle(page, '.xhe-viewer');
    await shoot(page, '.xhe-viewer', `chord-text-${view}`);
    await page.context().close();
  };

  const studio = async () => {
    const page = await newPage(browser, VIEWPORTS.desktop, files);
    await page.goto(`${server.url}/studio`);
    await settle(page, '#studio-score-scroll');
    await shoot(page, '#studio-score-scroll', 'studio');
    await page.context().close();
  };

  const jobs = [
    ...Object.keys(SCORES).map((id) => player(id, 'desktop')),
    // 多轨的 canon 在手机宽度下有 30 万像素高，排版规则已由另外两份覆盖。
    ...Object.keys(SCORES).filter((id) => SCORES[id] !== 'canon').map((id) => player(id, 'phone')),
    chordText('desktop'), chordText('phone'), manuscript, studio,
  ];
  try {
    await Promise.all(Array.from({ length: 3 }, async () => { for (let job; (job = jobs.shift());) await job(); }));
  } finally {
    await browser.close();
    server.stop();
  }
  const sorted = Object.fromEntries(Object.entries(result).sort());
  fs.writeFileSync(path.join(out, 'snapshots.json'), JSON.stringify(sorted, null, 2) + '\n');
  console.log(`已保存 ${Object.keys(sorted).length} 项到 ${out}`);
}

/** 播放时才出现的光标和高亮：记录浏览器算出来的样式。 */
async function playbackStyles(page, out) {
  const styles = await page.evaluate(() => {
    const host = document.createElement('div');
    host.innerHTML = `<div class="at-cursors"><div class="at-cursor-bar"></div><div class="at-cursor-beat"></div></div>
      <svg><g class="at-highlight"><text>5</text><path d="M0 0h1"></path></g></svg>`;
    document.querySelector('#score-scroll').append(host);
    const names = ['color', 'fill', 'stroke', 'stroke-width', 'background-color', 'border-left', 'border-radius', 'box-shadow', 'font-weight', 'font-size', 'z-index'];
    const rows = [...host.querySelectorAll('div, text, path')].map((element) => {
      const style = getComputedStyle(element);
      return `${element.tagName}.${element.getAttribute('class')}: ${names.map((name) => `${name}=${style.getPropertyValue(name)}`).join('; ')}`;
    });
    host.remove();
    return rows.join('\n');
  });
  fs.writeFileSync(path.join(out, 'playback-styles.txt'), styles + '\n');
  return styles;
}

async function exports(page, out) {
  const save = async (title, file) => {
    const waiting = page.waitForEvent('download', { timeout: 60_000 });
    await page.locator(`button[title="${title}"]`).evaluate((button) => button.click());
    await (await waiting).saveAs(path.join(out, file));
    return fs.readFileSync(path.join(out, file));
  };
  const pdf = await save('导出标准 A4 分页 PDF', 'export.pdf');
  const image = await save('导出高清 PNG 乐谱长图', 'export.png');
  await page.evaluate(() => { window.print = () => { window.__printed = document.getElementById('mimi-print-sheet').innerHTML; }; });
  await page.locator('button[title="打印乐谱"]').evaluate((button) => button.click());
  await page.waitForFunction(() => window.__printed, null, { timeout: 60_000 });
  return {
    'export-pdf': sha256(Buffer.from(pdf.toString('latin1').replace(/\/CreationDate \([^)]*\)|\/ID \[[^\]]*\]/g, ''), 'latin1')),
    'export-image': sha256(image),
    'export-print': sha256(await page.evaluate(() => window.__printed)),
  };
}

/** 两张图哪一块不同、差多少。 */
async function describeDifference(before, after) {
  const browser = await chromium.launch({ executablePath: CHROME, headless: true });
  try {
    const page = await browser.newPage();
    const url = (file) => `data:image/png;base64,${fs.readFileSync(file).toString('base64')}`;
    return await page.evaluate(async (urls) => {
      const [a, b] = await Promise.all(urls.map(async (src) => {
        const image = new Image();
        image.src = src;
        await image.decode();
        const canvas = new OffscreenCanvas(image.width, image.height);
        const context = canvas.getContext('2d', { willReadFrequently: true });
        context.drawImage(image, 0, 0);
        return context.getImageData(0, 0, image.width, image.height);
      }));
      if (a.width !== b.width || a.height !== b.height) return `尺寸 ${a.width}x${a.height} → ${b.width}x${b.height}`;
      let [count, most, left, top, right, bottom] = [0, 0, a.width, a.height, 0, 0];
      for (let i = 0; i < a.data.length; i += 4) {
        const delta = Math.max(Math.abs(a.data[i] - b.data[i]), Math.abs(a.data[i + 1] - b.data[i + 1]), Math.abs(a.data[i + 2] - b.data[i + 2]));
        if (!delta) continue;
        const [x, y] = [(i / 4) % a.width, Math.floor(i / 4 / a.width)];
        count += 1; most = Math.max(most, delta);
        left = Math.min(left, x); right = Math.max(right, x); top = Math.min(top, y); bottom = Math.max(bottom, y);
      }
      return `${count} 个像素，最大色差 ${most}/255，范围 (${left},${top})–(${right},${bottom})`;
    }, [url(before), url(after)]);
  } finally {
    await browser.close();
  }
}

async function compare(before, after) {
  const read = (folder) => JSON.parse(fs.readFileSync(path.join(folder, 'snapshots.json'), 'utf8'));
  const [a, b] = [read(before), read(after)];
  const names = [...new Set([...Object.keys(a), ...Object.keys(b)])].sort();
  let different = 0;
  for (const name of names) {
    if (a[name] === b[name]) { console.log(`一致  ${name}`); continue; }
    different += 1;
    const files = [before, after].map((folder) => path.join(folder, `${name}.png`));
    console.log(`不同  ${name}${files.every((file) => fs.existsSync(file)) ? `：${await describeDifference(...files)}` : ''}`);
  }
  console.log(different ? `${different} 项不同。` : `${names.length} 项全部一致。`);
  process.exitCode = different || !names.length ? 1 : 0;
}

const [command, first, second] = process.argv.slice(2);
if (command === 'capture' && first && second) await capture(first, second);
else if (command === 'compare' && first && second) await compare(first, second);
else { console.error('用法：capture <构建目录> <输出目录> | compare <改动前> <改动后>'); process.exitCode = 2; }
