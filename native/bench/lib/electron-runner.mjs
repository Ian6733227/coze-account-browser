import { performance } from 'node:perf_hooks';
import { spawn } from 'node:child_process';
import { join, resolve } from 'node:path';
import { existsSync, mkdirSync, cpSync, writeFileSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname } from 'node:path';
import { waitForJsonlType, readJsonl } from './jsonl.mjs';
import { assertOwnedRoot } from './ownership.mjs';
import { SAMPLE_SECONDS } from './schema.mjs';
import { collectExternalSeries } from './external-series.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const BENCH_ROOT = resolve(__dirname, '..');

export function prepareIsolatedElectronCopy(qaRoot, embeddedSource) {
  const dest = join(qaRoot, 'electron-isolated');
  if (!existsSync(dest)) {
    mkdirSync(dest, { recursive: true });
    cpSync(embeddedSource, dest, { recursive: true, filter: (src) => !src.includes('node_modules') });
    applyBenchHookPatch(dest);
  }
  writeFileSync(join(dest, 'ISOLATED_COPY.marker'), new Date().toISOString() + '\n', 'utf8');
  return dest;
}

function applyBenchHookPatch(copyRoot) {
  const browserTest = join(copyRoot, 'test/browser-test.cjs');
  if (!existsSync(browserTest)) throw new Error('isolated copy missing test/browser-test.cjs');
  let src = readFileSync(browserTest, 'utf8');
  const anchor =
    "if (process.argv.includes('--memory-check')) return require('./memory-test.cjs').run(ctx);";
  const hook = `if (process.argv.includes('--bench-compare')) {
    const entry = process.env.BENCH_PROTOCOL_ENTRY;
    if (!entry) throw new Error('BENCH_PROTOCOL_ENTRY required');
    return require(entry).run(ctx);
  }
  `;
  if (!src.includes('--bench-compare')) {
    if (!src.includes(anchor)) throw new Error('isolated copy browser-test.cjs missing memory-check anchor');
    src = src.replace(anchor, hook + anchor);
    writeFileSync(browserTest, src, 'utf8');
  }
}

export function resolveElectronExecutable(electronCopy) {
  if (process.env.ELECTRON_BIN && existsSync(process.env.ELECTRON_BIN)) {
    return process.env.ELECTRON_BIN;
  }
  const candidates = [];
  if (process.platform === 'darwin') {
    candidates.push(
      join(electronCopy, 'node_modules/electron/dist/Electron.app/Contents/MacOS/Electron'),
      join(electronCopy, 'node_modules/.bin/electron')
    );
  } else if (process.platform === 'win32') {
    candidates.push(
      join(electronCopy, 'node_modules/electron/dist/electron.exe'),
      join(electronCopy, 'node_modules/.bin/electron.cmd')
    );
  }
  candidates.push('electron');
  for (const c of candidates) {
    if (c === 'electron' || existsSync(c)) return c;
  }
  return 'electron';
}

export async function runElectronBench({
  electronCopy,
  dataRoot,
  benchUrl,
  accountCount,
  outputJsonl,
  externalSampler,
}) {
  assertOwnedRoot(dataRoot);
  mkdirSync(dataRoot, { recursive: true });
  const protocolEntry = join(BENCH_ROOT, 'electron', 'bench-memory-protocol.cjs');
  const exe = resolveElectronExecutable(electronCopy);
  const args = ['.', '--self-test', '--bench-compare', '--data-root', dataRoot];
  const started = performance.now();
  const child = spawn(exe, args, {
    cwd: electronCopy,
    env: {
      ...process.env,
      BENCH_PROTOCOL_ENTRY: protocolEntry,
      BENCH_FIXTURE_URL: benchUrl,
      BENCH_ACCOUNTS: String(accountCount),
      BENCH_OUTPUT: outputJsonl,
      COZE_MEMORY_ACCOUNTS: String(Math.max(accountCount, 1)),
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let stderr = '';
  child.stderr.on('data', (d) => { stderr += d; });
  try {
    const ready = await waitForJsonlType(outputJsonl, 'bench_ready', 180_000);
    const readyMs = performance.now() - started;
    if (!Array.isArray(ready.accounts) || ready.accounts.length !== accountCount || ready.accounts.some(a => a.ready !== true)) throw new Error('Loaded account count/readiness mismatch');
    const externalPromise = externalSampler
      ? collectExternalSeries(child.pid, SAMPLE_SECONDS, externalSampler)
      : null;
    await waitForJsonlType(outputJsonl, 'bench_done', 180_000);
    const externalSeries = externalPromise ? await externalPromise : null;
    const lines = await readJsonl(outputJsonl);
    const samples = lines.filter((l) => l.type === 'bench_sample');
    if (samples.length < SAMPLE_SECONDS) throw new Error(`electron samples ${samples.length}/${SAMPLE_SECONDS}`);
    return {
      status: 'ok',
      readyMs,
      firstReadyMs: ready.first_ready_ms,
      driverReadyMs: ready.started_to_ready_ms,
      lines,
      pid: child.pid,
      stderr,
      externalSeries,
    };
  } catch (err) {
    child.kill('SIGTERM');
    return { status: 'error', error: String(err), stderr, pid: child.pid };
  } finally {
    if (child.exitCode == null && child.signalCode == null) await new Promise((r) => child.once('exit', r));
  }
}