#!/usr/bin/env node
/**
 * Matched fixture workload for native vs Electron (read-only embedded baseline).
 * Apply native/bench/electron-memory-patch.diff only to an isolated copy — not embedded/**.
 */
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const __dirname = dirname(fileURLToPath(import.meta.url));
const counts = [0, 1, 5, 10];
const repeats = 3;
const runId = `bench-${Date.now()}`;
const outDir = join(__dirname, 'results', runId);
mkdirSync(outDir, { recursive: true });

const fixture = {
  runId,
  repeats,
  accountCounts: counts,
  phases: ['cold', 'idle', 'active_switch', 'background_task'],
  sampleSeconds: 30,
  note: 'Summed RSS attribution only for owned PIDs; ambient WebKit/WebView2 in unattributed_webkit_delta',
};

const results = [];
for (const count of counts) {
  for (let i = 0; i < repeats; i++) {
    results.push({
      count,
      repeat: i + 1,
      status: 'unverified_on_cursor_pro',
      native_mac: null,
      native_win: null,
      electron: null,
      memory: { summed_rss_bytes: null, private_footprint_bytes: null, unattributed_webkit_delta: null },
      cpu: { startup_ms_p50: null, startup_ms_p95: null, switch_ms_p50: null, switch_ms_p95: null },
    });
  }
}

writeFileSync(join(outDir, 'manifest.json'), JSON.stringify(fixture, null, 2) + '\n');
writeFileSync(join(outDir, 'runs.json'), JSON.stringify(results, null, 2) + '\n');
console.log(`Bench scaffold written to ${outDir}. Execute on matched M2/Windows CI with instrumentation scripts.`);