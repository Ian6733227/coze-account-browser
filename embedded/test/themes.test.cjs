'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {Store} = require('../src/store.cjs');
const {themes, knownTheme} = require('../src/themes.cjs');

function luminance(hex) {
  const [r, g, b] = hex.slice(1).match(/../g).map(value => parseInt(value, 16) / 255)
    .map(value => value <= .04045 ? value / 12.92 : ((value + .055) / 1.055) ** 2.4);
  return .2126 * r + .7152 * g + .0722 * b;
}
function contrast(first, second) {
  const a = luminance(first), b = luminance(second);
  return (Math.max(a, b) + .05) / (Math.min(a, b) + .05);
}

test('each bundled theme has readable text, selected rows and primary controls', () => {
  assert.equal(Object.keys(themes).length, 11);
  for (const [id, theme] of Object.entries(themes)) {
    assert.equal(knownTheme(id), true);
    for (const color of Object.values(theme.colors)) assert.match(color, /^#[0-9a-f]{6}$/);
    for (const surface of ['surface', 'sidebar', 'selected']) {
      for (const ink of ['text', 'muted']) {
        assert.ok(contrast(theme.colors[ink], theme.colors[surface]) >= 4.5, id + ' ' + ink + ' on ' + surface);
      }
    }
    assert.ok(contrast(theme.colors.primary, theme.colors['on-primary']) >= 4.5, id + ' primary');
  }
  for (const value of ['__proto__', 'constructor', null, {}, 'url(https://example.test)']) assert.equal(knownTheme(value), false);
});

test('theme persists alongside sidebar order and resume while account metadata stays untouched', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'coze-themes-'));
  t.after(() => fs.rmSync(root, {recursive:true, force:true}));
  const store = new Store(root), accountBytes = fs.readFileSync(store.file);
  store.setSidebarCollapsed(true);
  store.setResume(store.accounts[1].id, 'https://www.coze.cn/project/fixture');
  store.moveSidebarAccount(store.accounts[1].id, 'up', false, store.accounts[1].id);
  const resume = store.resume, order = store.sidebarOrder;
  for (const id of Object.keys(themes)) {
    store.setTheme(id);
    store.setPlatformView('doubao');
    store.setPlatformView('all');
    const next = new Store(root);
    assert.equal(next.theme, id);
    assert.equal(next.sidebarCollapsed, true);
    assert.deepEqual(next.resume, resume);
    assert.deepEqual(next.sidebarOrder, order);
    assert.deepEqual(fs.readFileSync(store.file), accountBytes);
  }
  const before = fs.readFileSync(store.uiFile);
  assert.throws(() => store.setTheme('unknown'));
  store.writeUI = () => { throw new Error('synthetic write failure'); };
  assert.throws(() => store.setTheme('paper'), /write failure/);
  assert.equal(store.theme, 'graphite');
  assert.deepEqual(fs.readFileSync(store.uiFile), before);
});

test('existing settings without a theme and unknown theme names use the classic appearance', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'coze-old-theme-'));
  t.after(() => fs.rmSync(root, {recursive:true, force:true}));
  const original = new Store(root);
  for (const data of [{sidebarCollapsed:true}, {sidebarCollapsed:true, theme:'future-theme'}]) {
    fs.writeFileSync(original.uiFile, JSON.stringify(data));
    const next = new Store(root);
    assert.equal(next.theme, 'classic');
    assert.equal(next.sidebarCollapsed, true);
  }
});
