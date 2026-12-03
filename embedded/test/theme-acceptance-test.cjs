'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const {Menu, nativeTheme} = require('electron');
const {Store} = require('../src/store.cjs');
const {themes} = require('../src/themes.cjs');

async function until(predicate, label) {
  const deadline = Date.now() + 15000;
  while (Date.now() < deadline) {
    if (await predicate()) return;
    await new Promise(resolve => setTimeout(resolve, 40));
  }
  throw new Error(label);
}

exports.run = async ({win, browser, store, root}) => {
  const shell = code => win.webContents.executeJavaScript(code);
  if (process.argv.includes('--theme-restart-check')) {
    assert.equal(store.theme, 'graphite');
    assert.equal(nativeTheme.themeSource, 'dark');
    await until(() => shell('document.documentElement.dataset.theme === "graphite"'), 'theme restored on cold start');
    assert.equal(await shell('document.documentElement.style.getPropertyValue("--surface")'), themes.graphite.colors.surface);
    console.log('PASS theme persists through a full application process restart');
    return;
  }
  for (const entry of store.accounts) {
    await browser.entry(entry.id).session.protocol.handle('https', () => new Response(
      '<!doctype html><title>匿名测试网页</title><script>window.fixture="preserved"</script>',
      {headers:{'Content-Type':'text/html; charset=utf-8'}}));
  }
  browser.openStartupAccounts();
  for (const entry of browser.entries.values()) await until(() => !entry.tabs[0].view.webContents.isLoading(), 'initial page');
  const first = store.accounts[0].id, accountBytes = fs.readFileSync(store.file);
  const ids = () => [...browser.entries.values()].map(entry => entry.tabs[0].view.webContents.id);
  const originalIDs = ids(), selected = browser.selected;
  const originalPopup = Menu.prototype.popup;
  let themeChoice;
  Menu.prototype.popup = function () {
    const target = themeChoice === '使用帮助与视频教程' ? this : this.items.find(item => item.label === '主题').submenu;
    const choice = target.items.find(item => item.label === themeChoice);
    assert.ok(choice, 'theme menu contains ' + themeChoice);
    choice.click();
  };
  try {
    for (const [id, theme] of Object.entries(themes)) {
      themeChoice = theme.label;
      await shell('document.querySelector("#more").click(); null');
      await until(() => shell(`document.documentElement.dataset.theme === ${JSON.stringify(id)}`), 'theme applied');
      const appearance = await shell(`({surface:document.documentElement.style.getPropertyValue('--surface'),
        text:document.documentElement.style.getPropertyValue('--text'),
        sidebar:getComputedStyle(document.querySelector('aside')).backgroundColor})`);
      assert.equal(appearance.surface, theme.colors.surface);
      assert.equal(appearance.text, theme.colors.text);
      const rgb = theme.colors.sidebar.slice(1).match(/../g).map(value => parseInt(value, 16)).join(', ');
      assert.equal(appearance.sidebar, 'rgb(' + rgb + ')');
      assert.equal(nativeTheme.themeSource, theme.scheme);
      await until(async () => await browser.entries.get(first).tabs[0].view.webContents.executeJavaScript('matchMedia("(prefers-color-scheme: dark)").matches') === (theme.scheme === 'dark'), 'website color-scheme preference');
      assert.equal(new Store(root).theme, id);
      assert.deepEqual(fs.readFileSync(store.file), accountBytes);
      assert.deepEqual(ids(), originalIDs);
      assert.equal(browser.selected, selected);
      assert.equal(await browser.entries.get(first).tabs[0].view.webContents.executeJavaScript('window.fixture'), 'preserved');
      for (const compact of [false, true]) {
        browser.setSidebarCollapsed(compact);
        await until(() => shell(`document.body.classList.contains('sidebar-collapsed') === ${compact}`), 'sidebar mode');
        const button = await shell(`(() => {const e=document.querySelector('#more'),r=e.getBoundingClientRect();return {text:e.innerText,width:r.width,bottom:r.bottom,height:innerHeight};})()`);
        assert.match(button.text, /更多/);
        assert.ok(button.width > 20 && button.bottom <= button.height);
      }
      browser.setSidebarCollapsed(false);
      await until(() => shell('!document.body.classList.contains("sidebar-collapsed")'), 'expanded preview');
      await shell('document.querySelector("#edit").click(); null');
      await until(() => shell('document.querySelector("#editor").open'), 'editor opened');
      await shell('document.querySelector("#cancel").click(); null');
      await until(() => !browser.overlay, 'editor closed');
      themeChoice='使用帮助与视频教程';
      await shell('document.querySelector("#more").click(); null');
      await until(() => shell(`document.querySelector('#help-frame').contentDocument?.documentElement.dataset.theme === ${JSON.stringify(id)}`), 'help theme applied');
      await shell('document.querySelector("#help-close").click(); null');
      await until(() => !browser.overlay, 'help closed');
      if (process.env.COZE_THEME_PREVIEW) {
        await shell('new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)))');
        fs.writeFileSync(process.env.COZE_THEME_PREVIEW + '-' + id + '.png', (await win.webContents.capturePage({x:0,y:40,width:232,height:760})).toPNG());
      }
    }
    assert.equal(await shell('document.querySelector("footer") === null'), true);
    assert.equal(await shell('document.querySelector("#reload-all").disabled'), false);
    console.log('PASS eleven themes through native picker, help/editor, compact/expanded access, persistence and unchanged accounts/live pages');
  } finally { Menu.prototype.popup = originalPopup; }
};
