#!/usr/bin/env node
/**
 * Matched native vs Electron benchmark coordinator (fixture-owned roots only).
 * Does not modify embedded/** — isolated copy under QA root only.
 */
import { mkdirSync, writeFileSync, readFileSync, rmSync, existsSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createOwnedRoot, ensureOwnedDataDir, assertSafeCleanTarget } from './lib/ownership.mjs';
import { startBenchFixtureServer } from './lib/fixture-server.mjs';
import { buildRunMatrix, SAMPLE_SECONDS, REPEATS, ACCOUNT_COUNTS } from './lib/schema.mjs';
import { runNativeBench } from './lib/native-runner.mjs';
import { runElectronBench, prepareIsolatedElectronCopy } from './lib/electron-runner.mjs';
import { sampleProcessTree as sampleDarwin } from './lib/sampler-darwin.mjs';
import { sampleProcessTree as sampleWin32 } from './lib/sampler-win32.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = resolve(__dirname, '../..');
const BASELINES = { darwin: 'f356ee93afc38b3455de0880b0f32a55fd83fc8e', win32: '420e4c8e2bc6793682e5e9f040bcc5347d3c7d4d' };

function parseArgs(argv) {
  const out = {
    qaParent: join(__dirname, 'results'),
    nativeExe: process.env.NATIVE_BENCH_EXE || '',
    platform: process.platform,
    dryRun: false,
    clean: false,
    viewport: '1280x800',
    acceptance: '',
  };
  for (let i = 2; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--dry-run') out.dryRun = true;
    else if (a === '--clean-owned') out.clean = true;
    else if (a === '--native-exe') out.nativeExe = argv[++i];
    else if (a === '--qa-parent') out.qaParent = argv[++i];
    else if (a === '--platform') out.platform = argv[++i];
    else if (a === '--acceptance-report') out.acceptance = argv[++i];
    else throw new Error('Unknown benchmark option: ' + a);
  }
  return out;
}

function sampleExternal(pid) {
  if (!pid) return null;
  if (process.platform === 'darwin') return sampleDarwin(pid);
  if (process.platform === 'win32') return sampleWin32(pid);
  return null;
}

function shaFile(path) {
  if (!existsSync(path)) return null;
  return createHash('sha256').update(readFileSync(path)).digest('hex');
}

async function main() {
  const opts = parseArgs(process.argv);
  const runId = `bench-${Date.now()}`;
  const ownedRoot = createOwnedRoot(opts.qaParent, runId);
  const outDir = join(ownedRoot, 'output');
  mkdirSync(outDir, { recursive: true });

  const nativeExeSha = opts.nativeExe ? shaFile(opts.nativeExe) : null;
  const manifest = {
    runId,
    createdAt: new Date().toISOString(),
    platform: opts.platform,
    arch: process.arch,
    osRelease: (await import('node:os')).release(),
    viewport: opts.viewport,
    accountCounts: ACCOUNT_COUNTS,
    repeats: REPEATS,
    sampleSeconds: SAMPLE_SECONDS,
    sampleIntervalSec: 1,
    cachePolicy: 'paired_alternate_no_purge',
    profiles: ['cold', 'warm'],
    nativeExe: opts.nativeExe || null,
    nativeExeSha256: nativeExeSha,
    expectedElectronSourceCommit: BASELINES[opts.platform] ?? null,
    backgroundPolicy: { electron: 'backgroundThrottling:false', native: 'documented_in_app' },
    ownedRoot,
    dryRun: opts.dryRun,
  };

  const matrix = buildRunMatrix();
  const results = [];

  if (opts.dryRun) {
    for (const cell of matrix) {
      results.push({ ...cell, status: 'dry_run', error: null, samples: null });
    }
    writeOutputs(outDir, manifest, results);
    console.log(`Dry-run manifest: ${join(outDir, 'manifest.json')}`);
    return 0;
  }

  if (!opts.nativeExe || !existsSync(opts.nativeExe)) {
    manifest.fatal = 'NATIVE_BENCH_EXE missing — fail fast (no null measurements)';
    results.push({ status: 'error', error: manifest.fatal });
    writeOutputs(outDir, manifest, results);
    process.exitCode = 2;
    return 2;
  }

  // This gate must be backed by actual native functional evidence, never model prose.
  const gate = opts.acceptance && existsSync(opts.acceptance) ? JSON.parse(readFileSync(opts.acceptance, 'utf8')) : null;
  if (!gate || gate.taskId !== 'COZE-NATIVE-COMPARE-20261204' || gate.status !== 'FUNCTIONAL_PARITY_PASS' || gate.platform !== process.platform || gate.nativeExecutableSha256 !== nativeExeSha || !Array.isArray(gate.features) || !gate.features.length || gate.features.some(f => f.status !== 'PASS' || !/^[0-9a-f]{64}$/.test(f.evidenceSha256 || ''))) {
    manifest.fatal = 'Functional parity gate missing, stale or incomplete; performance is not permitted';
    writeOutputs(outDir, manifest, [{status:'error',error:manifest.fatal}]); return 2;
  }
  const fixture = await startBenchFixtureServer();
  manifest.fixtureHtmlSha256 = fixture.htmlSha256;
  manifest.fixtureNodes = fixture.nodes;
  let electronCopy = null;
  try {
    const baseline = BASELINES[process.platform];
    if (opts.platform !== process.platform || !baseline) throw new Error('Measure on the exact target OS');
    const staged = join(ownedRoot, 'baseline');
    mkdirSync(staged, { mode: 0o700 });
    const zip = join(ownedRoot, 'baseline.zip');
    const archive = spawnSync('git', ['-C', REPO_ROOT, 'archive', '--format=zip', '-o', zip, baseline, 'embedded'], { encoding: 'utf8' });
    if (archive.status !== 0) throw new Error('Pinned baseline archive failed: ' + archive.stderr);
    const extract = process.platform === 'darwin'
      ? spawnSync('/usr/bin/ditto', ['-x', '-k', zip, staged])
      : spawnSync('tar.exe', ['-xf', zip, '-C', staged]);
    if (extract.status !== 0) throw new Error('Pinned baseline extraction failed');
    manifest.electronSourceCommit = baseline;
    manifest.electronSourceArchiveSHA256 = shaFile(zip);
    electronCopy = prepareIsolatedElectronCopy(ownedRoot, join(staged, 'embedded'));
    manifest.electronIsolatedCopy = electronCopy;
  } catch (e) {
    manifest.electronPrepareError = String(e);
  }

  const dataRoots = new Map();
  const sampler = (pid) => {
    if (!pid) return null;
    try {
      return sampleExternal(pid);
    } catch (err) {
      return { error: String(err) };
    }
  };

  for (const cell of matrix) {
    const key = `${cell.stack}-${cell.repeat}-${cell.count}`;
    if (cell.profile === 'cold') {
      const dr = join(ownedRoot, `data-${cell.stack}-r${cell.repeat}-c${cell.count}`);
      ensureOwnedDataDir(dr, `${runId}-${cell.stack}-r${cell.repeat}-c${cell.count}`);
      dataRoots.set(key, dr);
    }
    const dataRoot = dataRoots.get(key);
    if (!dataRoot) {
      results.push({ ...cell, status: 'error', error: `warm profile missing cold data root for repeat ${cell.repeat} count ${cell.count}` });
      continue;
    }
    const jsonl = join(outDir, `${cell.stack}-${cell.profile}-c${cell.count}-r${cell.repeat}.jsonl`);
    const benchUrl = fixture.baseUrl;

    const runMeta = { ...cell, jsonl, dataRoot, benchUrl };
    fixture.resetNavigationCounts();
    let probe;
    try {
      if (cell.stack === 'native') {
        probe = await runNativeBench({
          exePath: opts.nativeExe,
          dataRoot,
          benchUrl,
          accountCount: cell.count,
          outputJsonl: jsonl,
          externalSampler: sampler,
        });
      } else {
        if (!electronCopy) throw new Error('electron isolated copy unavailable');
        probe = await runElectronBench({
          electronCopy,
          dataRoot,
          benchUrl,
          accountCount: cell.count,
          outputJsonl: jsonl,
          externalSampler: sampler,
        });
      }
      if (probe.status !== 'ok') {
        results.push({ ...runMeta, status: 'error', error: probe.error, stderr: probe.stderr, pid: probe.pid });
        continue;
      }
      const lines = probe.lines || [];
      const samples = lines.filter((l) => l.type === 'bench_sample');
      const counts = Object.values(fixture.navigationCounts());
      if (counts.length !== cell.count || counts.some(n => n !== 1)) {
        throw new Error('Expected exactly one initial page navigation per account: ' + JSON.stringify(counts));
      }
      const ready = lines.find((l) => l.type === 'bench_ready');
      const unattributed = lines
        .map((s) => s.unattributed_webkit || s.webview2_unattributed)
        .filter(value => Array.isArray(value) ? value.length > 0 : Boolean(value));
      const observations = probe.externalSeries ?? [];
      const consistentBackground = cell.count === 0 || samples.length === SAMPLE_SECONDS &&
        ready.accounts.every(({id}) => {
          const initial = samples[0].page?.find(a => a.id === id);
          const final = samples.at(-1).page?.find(a => a.id === id);
          return initial && final && final.tick > initial.tick && final.bg > initial.bg;
        });
      const processEvidence = observations.length === SAMPLE_SECONDS && samples.every(sample => {
        const snapshot = observations.find(o => o.second === sample.second);
        const pids = sample.webview2 ?? sample.electron?.pids ?? [];
        return snapshot && !snapshot.error && Array.isArray(snapshot.closurePids) &&
          snapshot.closurePids.includes(probe.pid) && pids.every(p => snapshot.closurePids.includes(p.pid)) &&
          (!cell.count || (pids.length > 0 && unattributed.length === 0));
      });
      results.push({
        ...runMeta,
        status: 'ok',
        readyMs: probe.readyMs,
        pid: probe.pid,
        samples: samples.length,
        externalPidSeries: probe.externalSeries,
        telemetry: ready?.accounts,
        viewports: ready.accounts.map(({viewport}) => viewport),
        consistentBackground,
        processEvidence,
        firstReadyMs: probe.firstReadyMs ?? null,
        initialNavigations: counts,
        unattributed_webkit: unattributed,
        note: unattributed.length
          ? 'Do not claim native memory win without attributing reparented WebKit/WebView2'
          : undefined,
      });
    } catch (err) {
      results.push({ ...runMeta, status: 'error', error: String(err) });
    }
  }

  await fixture.close();
  for (const row of results.filter(r => r.status === 'ok' && r.stack === 'native')) {
    const other = results.find(r => r.stack === 'electron' && r.count === row.count && r.profile === row.profile && r.repeat === row.repeat);
    if (other?.status !== 'ok') continue;
    const geometry = list => list.map(v => v && `${v.width}x${v.height}`).sort();
    const matchedViewport = row.viewports.every(v => v?.width > 0 && v?.height > 0) &&
      other.viewports.every(v => v?.width > 0 && v?.height > 0) &&
      JSON.stringify(geometry(row.viewports)) === JSON.stringify(geometry(other.viewports));
    const matchedWorkload = matchedViewport && row.consistentBackground && other.consistentBackground;
    const assessment = { matchedViewport, matchedWorkload, wholeProcessComparison: matchedWorkload && row.processEvidence && other.processEvidence };
    row.pair = assessment;
    other.pair = assessment;
  }
  writeOutputs(outDir, manifest, results);
  console.log(`Bench complete: ${outDir}`);

  if (opts.clean) {
    assertSafeCleanTarget(ownedRoot, REPO_ROOT);
    rmSync(ownedRoot, { recursive: true, force: true });
    console.log(`Cleaned owned root ${ownedRoot}`);
  }
  const failed = results.some((r) => r.status === 'error' || !r.pair?.matchedWorkload);
  return failed ? 1 : 0;
}

function writeOutputs(outDir, manifest, results) {
  writeFileSync(join(outDir, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n', 'utf8');
  writeFileSync(join(outDir, 'runs.json'), JSON.stringify(results, null, 2) + '\n', 'utf8');
}

main().then((code) => {
  if (code) process.exitCode = code;
});
