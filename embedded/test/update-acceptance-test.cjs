'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const {Menu} = require('electron');
const {Store} = require('../src/store.cjs');
exports.run = async ({win,browser,store,updater,root}) => {
  const toolbar=require('./toolbar-driver.cjs');
  const shell = code => win.webContents.executeJavaScript(code);
  const until = async predicate => { for(let n=0;n<200;n++){if(await predicate())return;await new Promise(r=>setTimeout(r,25));}throw new Error('UI update timed out'); };
  updater.preferences('auto',true);
  const bytes=fs.readFileSync(store.file), original=Menu.prototype.popup;
  let action;
  Menu.prototype.popup=function(){action(this);};
  try {
    for(const compact of [false,true]){
      browser.setSidebarCollapsed(compact);
      await until(()=>shell(`document.body.classList.contains('sidebar-collapsed')===${compact}`));
      const button=await shell(`(()=>{const e=document.querySelector('#more'),r=e.getBoundingClientRect();return {text:e.innerText,bottom:r.bottom,height:innerHeight,width:r.width};})()`);
      assert.match(button.text,/更多/);assert.ok(button.bottom<=button.height&&button.width>20);
    }
    action=menu=>{assert.equal(menu.items[0].label,'当前版本 2.4.15');menu.items.find(x=>x.label==='自动检查并下载').click({checked:false});};
    Menu.prototype.popup=original;
    await toolbar.open(win,'软件更新…',action);
    Menu.prototype.popup=function(){action(this);};
    await until(()=>!updater.automatic);
    action=menu=>menu.items.find(x=>x.label==='更新来源').submenu.items.find(x=>x.label==='GitHub').click();
    Menu.prototype.popup=original;
    await toolbar.open(win,'软件更新…',action);
    Menu.prototype.popup=function(){action(this);};
    await until(()=>updater.source==='github');
    assert.equal(JSON.parse(fs.readFileSync(updater.preferencesFile)).source,'github');
    action=menu=>menu.items.find(x=>x.label==='检查并下载更新').click();
    Menu.prototype.popup=original;
    await toolbar.open(win,'软件更新…',action);
    Menu.prototype.popup=function(){action(this);};
    await until(()=>updater.state.phase==='error');
    await until(()=>shell('document.querySelector("#more").title.includes("重试")'));
    action=menu=>menu.items.find(x=>x.label==='每 30 分钟刷新').click();
    await shell('document.querySelector("#reload-all").dispatchEvent(new MouseEvent("contextmenu",{bubbles:true}));null');
    await until(()=>store.refreshMinutes===30);
    assert.equal(new Store(root).refreshMinutes,30);
    assert.equal(browser.refreshTimer._idleTimeout,30*60*1000);
    let refreshes=0;const reload=browser.reloadAll;browser.reloadAll=()=>refreshes++;
    browser.refreshTimer._onTimeout();assert.equal(refreshes,1);
    browser.setOverlay(true);browser.refreshTimer._onTimeout();assert.equal(refreshes,1);browser.setOverlay(false);
    browser.reloadAll=reload;
    browser.setRefreshMinutes(0);
    assert.deepEqual(fs.readFileSync(store.file),bytes);
    assert.equal(await shell('document.querySelector("footer")===null'),true);
    console.log('PASS native update menu, offline retry, source/automatic preferences, compact access, refresh schedule/overlay guard and unchanged accounts');
  } finally {Menu.prototype.popup=original;}
};
