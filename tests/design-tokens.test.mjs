import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const tokens = JSON.parse(read('design/tokens.json'));
const css = read('src/styles/tokens.css');
const theme = css.slice(css.indexOf('@theme'), css.indexOf('\n}', css.indexOf('@theme')));
const darkStart = css.indexOf('html[data-theme="auto"]');
const dark = css.slice(darkStart, css.indexOf('\n  }', darkStart));

const kebab = (name) => name.replace(/[A-Z]/g, (letter) => `-${letter.toLowerCase()}`);
const value = (block, name) => block.match(new RegExp(`--${name}: ([^;]+);`))?.[1];

function luminance(hex) {
  const [r, g, b] = [1, 3, 5].map((at) => Number.parseInt(hex.slice(at, at + 2), 16) / 255)
    .map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}
function contrast(a, b) {
  const [high, low] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (high + 0.05) / (low + 0.05);
}

test('网页颜色与 design/tokens.json 一致', () => {
  for (const [name, [light, darkValue]] of Object.entries(tokens.color)) {
    assert.equal(value(theme, `color-${kebab(name)}`), light, `浅色 ${name}`);
    // 网页乐谱在深色外观下仍是浅色纸，这是有意与 Mac 不同的一处。
    if (name === 'scorePaper') assert.equal(value(dark, 'color-score-paper'), undefined);
    else assert.equal(value(dark, `color-${kebab(name)}`), darkValue, `深色 ${name}`);
  }
});

test('网页字号和圆角与 design/tokens.json 一致', () => {
  for (const [name, size] of Object.entries(tokens.fontSize)) assert.equal(value(theme, `text-${name}`), `${size}px`, name);
  for (const [name, size] of Object.entries(tokens.radius)) assert.equal(value(theme, `radius-${name}`), `${size}px`, name);
});

test('文字对比度不低于 4.5:1，琴弦不低于 3:1', () => {
  for (const mode of [0, 1]) {
    const color = (name) => tokens.color[name][mode];
    for (const background of ['ground', 'surface']) {
      for (const text of ['ink', 'muted', 'woundText', 'soundingText']) {
        assert.ok(contrast(color(text), color(background)) >= 4.5, `${['浅色', '深色'][mode]} ${text} / ${background}`);
      }
    }
    for (const line of ['wound', 'plain', 'sounding']) {
      assert.ok(contrast(color(line), color('ground')) >= 3, `${['浅色', '深色'][mode]} ${line}`);
    }
    assert.ok(contrast(color('ground'), color('ink')) >= 4.5, '主按钮文字');
  }
});
