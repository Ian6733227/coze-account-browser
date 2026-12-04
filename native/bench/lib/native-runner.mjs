import { performance } from 'node:perf_hooks';
import { spawn } from 'node:child_process';
import { basename, join } from 'node:path';
import { copyFileSync, existsSync, writeFileSync } from 'node:fs';
import { waitForJsonlType, readJsonl } from './jsonl.mjs';
import { assertOwnedRoot } from './ownership.mjs';
import { SAMPLE_SECONDS, SAMPLE_INTERVAL_SEC } from './schema.mjs';
import { collectExternalSeries } from './external-series.mjs';
import {
  assertBenchToken,
  assertBenchAccountCount,
  parseBenchUrl,
  NATIVE_BENCH_TOKEN,
} from './bench-driver-contract.mjs';
import { resolveMacQaBenchExecutable } from './qa-launch-darwin.mjs';
import { assertWin32QaBeforeDataTouch, resolveWin32QaBenchExecutable } from './qa-launch-win32.mjs';

function resolveAndValidateLaunch({ exePath, dataRoot, benchUrl, accountCount, env }) {
  assertBenchAccountCount(accountCount);
  parseBenchUrl(benchUrl);
  assertBenchToken(env);
  assertOwnedRoot(dataRoot);
  if (process.platform === 'darwin') {
    return resolveMacQaBenchExecutable(exePath).exePath;
  } else if (process.platform === 'win32') {
    assertWin32QaBeforeDataTouch({ exePath, dataRoot });
    return resolveWin32QaBenchExecutable(exePath).exePath;
  }
  throw new Error('Native performance probe requires macOS or Windows');
}

export async function runNativeBench({
  exePath,
  dataRoot,
  benchUrl,
  accountCount,
  outputJsonl,
  env = {},
  externalSampler,
}) {
  const spawnEnv = { ...process.env, ...env, NATIVE_BENCH_TOKEN };
  const resolvedExe = resolveAndValidateLaunch({
    exePath,
    dataRoot,
    benchUrl,
    accountCount,
    env: spawnEnv,
  });
  const root = assertOwnedRoot(dataRoot);
  const nativeOutput = join(root, basename(outputJsonl));
  if (!/^native-(cold|warm)-c\d+-r\d+\.jsonl$/.test(basename(nativeOutput)) || existsSync(nativeOutput))
    throw new Error('Expected a fresh JSONL result inside this run profile');
  const marker = join(root, 'bench.marker');
  if (!existsSync(marker)) writeFileSync(marker, 'native-bench\n', { flag: 'wx', mode: 0o600 });

  const args = [
    '--bench-mode',
    '--bench-url', benchUrl,
    '--bench-accounts', String(accountCount),
    '--bench-output', nativeOutput,
    '--data-root', root,
  ];

  const started = performance.now();
  const child = spawn(resolvedExe, args, {
    env: spawnEnv,
    stdio: ['ignore', 'pipe', 'pipe'],
  });

  let stderr = '';
  child.stderr.on('data', (d) => { stderr += d; });
  child.stdout.resume();
  const exit = new Promise(resolve => {
    child.once('exit', (code, signal) => resolve({code, signal}));
    child.once('error', error => resolve({error: String(error)}));
  });
  function beforeExit(stage, pending) {
    return Promise.race([pending, exit.then(state => {
      throw new Error(`${stage}: native process exited early (${JSON.stringify(state)})`);
    })]);
  }

  try {
    const ready = await beforeExit('readiness', waitForJsonlType(nativeOutput, 'bench_ready', 120_000));
    const readyMs = performance.now() - started;
    if (!Array.isArray(ready.accounts) || ready.accounts.length !== accountCount || ready.accounts.some(a => a.ready !== true)) throw new Error("Loaded account count/readiness mismatch");
    const externalPromise = externalSampler
      ? collectExternalSeries(child.pid, SAMPLE_SECONDS, externalSampler)
      : null;
    await waitSamples(nativeOutput, SAMPLE_SECONDS);
    const externalSeries = externalPromise ? await externalPromise : null;
    await waitForJsonlType(nativeOutput, 'bench_done', 60_000);
    const lines = await readJsonl(nativeOutput);
    const state = await exit;
    if (state.code !== 0) throw new Error(`Native process did not shut down normally: ${JSON.stringify(state)}`);
    copyFileSync(nativeOutput, outputJsonl);
    return { status: 'ok', readyMs, firstReadyMs: ready.first_ready_ms, driverReadyMs: ready.started_to_ready_ms, lines, pid: child.pid, stderr, externalSeries };
  } catch (err) {
    try { child.kill('SIGTERM'); } catch { /* ignore */ }
    await exit;
    if (existsSync(nativeOutput)) copyFileSync(nativeOutput, outputJsonl);
    return { status: 'error', error: String(err), stderr, pid: child.pid };
  }
}

async function waitSamples(path, count) {
  const deadline = Date.now() + count * SAMPLE_INTERVAL_SEC * 1000 + 15_000;
  while (Date.now() < deadline) {
    const lines = await readJsonl(path);
    const samples = lines.filter((l) => l.type === 'bench_sample');
    if (samples.length >= count) return samples;
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error(`Expected ${count} bench_sample lines`);
}
