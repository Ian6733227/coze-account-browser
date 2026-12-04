'use strict';
// Native Windows packaged GUI + CLI acceptance (synthetic pages only).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const { execFile } = require('node:child_process');
const { promisify } = require('node:util');
const execute = promisify(execFile);
const { COMPACT_LEFT } = require('../src/browser.cjs');
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
async function until(fn, label, ms = 20000) {
  const end = Date.now() + ms;
  while (Date.now() < end) { if (await fn()) return; await sleep(50); }
  throw new Error(`Timed out: ${label}`);
}

exports.run = async ({ app, win, browser, store, root, control }) => {
  if (process.platform !== 'win32') throw new Error('windows-packaged-acceptance 仅适用于 win32。');
  const cli = async (...args) => {
    const env = { ...process.env, ELECTRON_RUN_AS_NODE: '1', COZE_BROWSER_APP: process.execPath };
    const { stdout } = await execute(process.execPath, [path.join(__dirname, '../src/cli.cjs'), ...args, '--data-root', root],
      { env, timeout: 30000, maxBuffer: 1024 * 1024 });
    const reply = JSON.parse(stdout);
    assert.equal(reply.ok, true, stdout);
    return reply.result;
  };
  const server = http.createServer((req, res) => {
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end('<!doctype html><title>Win synthetic</title><body><h1>合成页</h1></body>');
  });
  await new Promise((resolve, reject) => server.listen(0, '127.0.0.1', err => err ? reject(err) : resolve()));
  browser.home = `http://127.0.0.1:${server.address().port}/`;
  try {
    browser.openStartupAccounts();
    assert.ok(store.accounts.filter(a => !a.archived).length >= 5);
    assert.equal((await cli('accounts')).accounts.length, store.accounts.length);
    const bin = path.join(__dirname,'../bin');
    const psQuote = value => "'" + value.replace(/'/g,"''") + "'";
    const wrapperEnv=require('../src/windows-shell.cjs').shellEnv();
    delete wrapperEnv.ELECTRON_RUN_AS_NODE;
    const cmdReply=await execute('powershell.exe',['-NoProfile','-NonInteractive','-Command',
      `[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false);& ${psQuote(path.join(bin,'coze-browser.cmd'))} status --data-root ${psQuote(root)};exit $LASTEXITCODE`],{env:wrapperEnv,timeout:30000});
    assert.equal(JSON.parse(cmdReply.stdout).ok,true);
    assert.equal(JSON.parse(cmdReply.stdout).result.accounts[0].name,store.accounts[0].name);
    const psReply=await execute('powershell.exe',['-NoProfile','-NonInteractive','-File',path.join(bin,'coze-browser.ps1'),'status','--data-root',root],{env:wrapperEnv,timeout:30000});
    assert.equal(JSON.parse(psReply.stdout).ok,true);
    assert.equal(JSON.parse(psReply.stdout).result.accounts[0].name,store.accounts[0].name);

    const selected = (await cli('status')).selected;
    await cli('switch', '2');
    assert.notEqual((await cli('status')).selected, selected);
    await cli('sidebar', 'collapse');
    assert.equal((await cli('status')).sidebarCollapsed, true);
    await cli('sidebar', 'expand');
    store.setSidebarCollapsed(true);
    browser.setSidebarCollapsed(true);
    await until(async () => await win.webContents.executeJavaScript('document.body.classList.contains("sidebar-collapsed")'), 'compact footer');
    assert.equal(browser.attached.getBounds().x, COMPACT_LEFT);
    win.close();
    await until(() => win.isMinimized(), 'X minimizes');
    assert.equal((await cli('status')).selected, browser.selected);
    app.emit('activate');
    await until(() => win.isVisible() && !win.isMinimized(), 'restore after minimize');
    console.log('PASS windows packaged CLI, compact sidebar and minimize');
  } finally {
    server.close();
  }
};