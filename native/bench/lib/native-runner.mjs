import { performance } from 'node:perf_hooks';
import { spawn } from 'node:child_process';
import { join } from 'node:path';
import { mkdirSync, writeFileSync } from 'node:fs';
import { waitForJsonlType, readJsonl } from './jsonl.mjs';
import { assertOwnedRoot } from './ownership.mjs';
import { SAMPLE_SECONDS, SAMPLE_INTERVAL_SEC } from './schema.mjs';
import { collectExternalSeries } from './external-series.mjs';

export async function runNativeBench({
  exePath,
  dataRoot,
  benchUrl,
  accountCount,
  outputJsonl,
  env = {},
  externalSampler,
}) {
  assertOwnedRoot(dataRoot);
  mkdirSync(dataRoot, { recursive: true });
  writeFileSync(join(dataRoot, 'bench.marker'), 'native-bench\n', 'utf8');

  const args = [
    '--bench-mode',
    '--bench-url', benchUrl,
    '--bench-accounts', String(accountCount),
    '--bench-output', outputJsonl,
    '--data-root', dataRoot,
  ];

  const started = performance.now();
  const child = spawn(exePath, args, {
    env: { ...process.env, ...env, NATIVE_BENCH_TOKEN: 'native-compare-bench-v1' },
    stdio: ['ignore', 'pipe', 'pipe'],
  });

  let stderr = '';
  child.stderr.on('data', (d) => { stderr += d; });

  try {
    const ready = await waitForJsonlType(outputJsonl, 'bench_ready', 120_000);
    const readyMs = performance.now() - started;
    if (!Array.isArray(ready.accounts) || ready.accounts.length !== accountCount || ready.accounts.some(a => a.ready !== true)) throw new Error("Loaded account count/readiness mismatch");
    const externalPromise = externalSampler
      ? collectExternalSeries(child.pid, SAMPLE_SECONDS, externalSampler)
      : null;
    await waitSamples(outputJsonl, SAMPLE_SECONDS);
    const externalSeries = externalPromise ? await externalPromise : null;
    await waitForJsonlType(outputJsonl, 'bench_done', 60_000);
    const lines = await readJsonl(outputJsonl);
    await waitExit(child);
    return { status: 'ok', readyMs, firstReadyMs: ready.first_ready_ms, driverReadyMs: ready.started_to_ready_ms, lines, pid: child.pid, stderr, externalSeries };
  } catch (err) {
    try { child.kill('SIGTERM'); } catch { /* ignore */ }
    await waitExit(child);
    return { status: 'error', error: String(err), stderr, pid: child.pid };
  }
}

function waitExit(child) {
  if (child.exitCode != null) return Promise.resolve();
  return new Promise((r) => child.once('exit', r));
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