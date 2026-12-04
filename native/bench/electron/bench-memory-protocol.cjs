'use strict';
/**
 * Loaded only from isolated Electron copy via BENCH_PROTOCOL_ENTRY (absolute path).
 * Does not modify canonical embedded/**.
 */
const fs = require('node:fs');
const assert = require('node:assert/strict');

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const SAMPLE_SECONDS = 30;
const INTERVAL_MS = 1000;

function appendJsonl(path, obj) {
  fs.appendFileSync(path, JSON.stringify(obj) + '\n', 'utf8');
}

async function until(fn, label, limit = 60_000) {
  const end = Date.now() + limit;
  while (Date.now() < end) {
    if (await fn()) return;
    await sleep(50);
  }
  throw new Error(`Timed out: ${label}`);
}

exports.run = async ({ app, browser, store }) => {
  const benchUrl = process.env.BENCH_FIXTURE_URL;
  const output = process.env.BENCH_OUTPUT;
  const wanted = Number.parseInt(process.env.BENCH_ACCOUNTS || '1', 10);
  assert.ok(benchUrl, 'BENCH_FIXTURE_URL');
  assert.ok(output, 'BENCH_OUTPUT');
  const started = Date.now();

  if (wanted === 0) {
    for (const a of store.accounts.filter((x) => !x.archived)) store.toggleArchive(a.id);
  } else {
    while (store.accounts.filter((a) => !a.archived).length < wanted) {
      store.add(`扣子账号 ${store.accounts.length + 1}`);
    }
    for (const extra of store.accounts.filter((a) => !a.archived).slice(wanted)) {
      store.toggleArchive(extra.id);
    }
  }
  const open = store.accounts.filter((a) => !a.archived);
  assert.equal(open.length, wanted);

  const fixture = new URL(benchUrl);
  assert.equal(fixture.protocol, 'http:');
  assert.equal(fixture.hostname, '127.0.0.1');
  assert.ok(fixture.port && !fixture.username && !fixture.password);
  const selectFixture = (accountId) => {
    const url = new URL(fixture);
    url.searchParams.set('account', String(accountId));
    return url.href;
  };
  // Affect only the isolated test instance. Startup itself follows the product flow.
  browser.homeFor = selectFixture;
  const originalEnsure = browser.ensure.bind(browser);
  browser.ensure = (id) => originalEnsure(id, selectFixture(id));
  browser.openStartupAccounts();

  const reloadProbe = '({stored:localStorage.getItem("bench-account"),cookie:document.cookie,visibility:document.visibilityState,account:window.__benchReady?.account,rows:document.querySelectorAll("#list>.row").length,viewport:{width:innerWidth,height:innerHeight}})';
  let firstReadyAt = null;
  const accounts = await Promise.all(open.map(async account => {
    const id = String(account.id);
    const wc = browser.entries.get(account.id).tabs[0].view.webContents;
    await until(() => !wc.isLoading() && wc.getURL() === selectFixture(id), "load " + id, 60_000);
    const probe = await wc.executeJavaScript(reloadProbe);
    assert.equal(probe.stored, id);
    assert.equal(probe.account, id);
    assert.equal(probe.rows, 400);
    assert.ok(probe.cookie.split('; ').includes('bench_account=' + encodeURIComponent(id)));
    if (firstReadyAt === null) {
      firstReadyAt = Date.now();
      appendJsonl(output, { type: 'bench_first_ready', ts: firstReadyAt });
    }
    return { id, ...probe, ready: true };
  }));

  appendJsonl(output, {
    type: 'bench_ready',
    ts: Date.now(),
    started_to_ready_ms: Date.now() - started,
    first_ready_ms: firstReadyAt === null ? null : firstReadyAt - started,
    accounts,
    background_policy: 'backgroundThrottling:false',
  });

  for (let sec = 1; sec <= SAMPLE_SECONDS; sec++) {
    await sleep(INTERVAL_MS);
    const byType = {};
    let sumWs = 0;
    const pids = [];
    for (const metric of app.getAppMetrics()) {
      const type = metric.type || 'Unknown';
      const mem = metric.memory || {};
      const ws = Number(mem.workingSetSize) || 0;
      byType[type] = (byType[type] || 0) + ws;
      sumWs += ws;
      if (metric.pid) pids.push({ pid: metric.pid, type });
    }
    const pageTelemetry = [];
    for (const account of open) {
      const wc = browser.entries.get(account.id).tabs[0].view.webContents;
      const probe = await wc.executeJavaScript(
        '({tick:window.__benchReady?.tick||0,bg:window.__benchReady?.bg||0,visibility:window.__benchReady?.visibility||document.visibilityState})'
      );
      pageTelemetry.push({ id: String(account.id), ...probe });
    }
    appendJsonl(output, {
      type: 'bench_sample',
      ts: Date.now(),
      second: sec,
      electron: { byType, totalWorkingSetKb: sumWs, pids },
      page: pageTelemetry,
    });
  }

  appendJsonl(output, { type: 'bench_done', ts: Date.now(), exit: 'normal' });
  app.quit();
};