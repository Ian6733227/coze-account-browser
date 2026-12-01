'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');

async function until(predicate, label) {
  const deadline = Date.now() + 15000;
  while (Date.now() < deadline) {
    if (await predicate()) return;
    await new Promise(resolve => setTimeout(resolve, 50));
  }
  throw new Error(label);
}

exports.run = async ({win, browser, store}) => {
  const shell = script => win.webContents.executeJavaScript(script);
  for (const [index, account] of store.accounts.entries()) {
    const entry = browser.entry(account.id);
    await entry.session.protocol.handle('https', () => new Response(`<!doctype html><meta charset="utf-8"><title>合成账号 ${index + 1}</title>
      <body style="font:24px sans-serif;padding:40px"><h1>合成测试网页 ${index + 1}</h1><p>没有真实账号资料</p>
      <script>document.cookie='fixture=${index}; Max-Age=86400; SameSite=Lax; Secure';localStorage.setItem('reloads',String(Number(localStorage.getItem('reloads')||0)+1));</script>`,
      {headers: {'Content-Type': 'text/html; charset=utf-8'}}));
  }
  browser.openStartupAccounts();
  const first = store.accounts[0];
  const child = browser.makeTab(browser.entries.get(first.id));
  await child.view.webContents.loadURL('https://www.coze.cn/session/fixture');
  const closed = store.accounts.at(-1);
  await browser.pause(closed.id);
  const tabs = [...browser.entries.values()].flatMap(entry => entry.tabs);
  for (const tab of tabs) await until(() => !tab.view.webContents.isLoading(), 'initial pages');
  const counters = await Promise.all(tabs.map(tab => tab.view.webContents.executeJavaScript('Number(localStorage.getItem("reloads"))')));
  const selection = browser.selected;
  assert.equal(await shell('document.querySelector("footer")'), null);
  for (const compact of [false, true]) {
    browser.setSidebarCollapsed(compact);
    await until(() => shell(`document.body.classList.contains('sidebar-collapsed') === ${compact}`), 'sidebar render');
    const button = await shell(`(() => {
      const e=document.querySelector('#reload-all'),b=e.getBoundingClientRect();
      return {width:b.width,top:b.top,bottom:b.bottom,height:innerHeight,text:e.innerText,disabled:e.disabled};
    })()`);
    assert.ok(button.width > 20 && button.top >= 0 && button.bottom <= button.height);
    assert.match(button.text, /全部刷新/);
    assert.equal(button.disabled, false);
    await shell('document.querySelector("#reload-all").click(); null');
    await until(async () => {
      const values = await Promise.all(tabs.map(tab => tab.view.webContents.executeJavaScript('Number(localStorage.getItem("reloads"))').catch(() => 0)));
      return values.every((value, index) => value > counters[index]);
    }, 'all primary and child pages reload');
    for (const [index, tab] of tabs.entries()) {
      await until(() => !tab.view.webContents.isLoading(), 'reload complete');
      counters[index] = await tab.view.webContents.executeJavaScript('Number(localStorage.getItem("reloads"))');
    }
    assert.equal(browser.selected, selection);
    assert.equal(browser.entries.get(closed.id).tabs.length, 0);
    for (const [index, account] of store.accounts.slice(0, -1).entries()) {
      assert.equal(await browser.entries.get(account.id).tabs[0].view.webContents.executeJavaScript('document.cookie'), 'fixture=' + index);
    }
    const bounds = browser.attached.getBounds();
    const [, height] = win.getContentSize();
    assert.equal(bounds.y + bounds.height, height);
    if (process.env.COZE_REFRESH_PREVIEW) {
      fs.writeFileSync(process.env.COZE_REFRESH_PREVIEW + (compact ? '-compact.png' : '-expanded.png'), (await win.webContents.capturePage()).toPNG());
    }
  }
  console.log('PASS no bottom strip, full-height webpage, expanded/compact batch refresh, background/child pages, closed accounts and isolated cookies');
};
