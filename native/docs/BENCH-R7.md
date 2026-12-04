# R7 — matched benchmark harness

**Scope:** `native/bench/**` + this doc. **No measurements on Pro.** Canonical `embedded/**` (420e4c8) read-only.

## What runs

| Piece | Role |
|-------|------|
| `run-bench.mjs` | Coordinator: accounts **[0,1,5,10]**, **3** reps, **cold/warm**, paired **native↔electron** order, **30×1s** samples |
| `lib/fixture-server.mjs` | Loopback fixture — **400 rows / ~2000 DOM**, 1 Hz tick, **SSE** `/bench/stream`, per-account **cookie/localStorage** |
| `electron/bench-memory-protocol.cjs` | Isolated Electron entry via `BENCH_PROTOCOL_ENTRY` — loads all accounts, `app.getAppMetrics` JSONL |
| `lib/native-runner.mjs` | Spawns native with bench flags; **fail-fast** if no `bench_ready` |
| `lib/sampler-darwin.mjs` | `ps` RSS closure |
| `lib/sampler-win32.mjs` | PowerShell `Get-Process` WorkingSet64 |

## Commands (Codex / CI host)

```bash
cd native/bench
npm test
export NATIVE_BENCH_EXE=/path/to/native/app
node run-bench.mjs --acceptance-report /path/to/verified-functional-parity.json
```

`--dry-run` writes manifest/matrix only (no null measurements). Missing `NATIVE_BENCH_EXE` → **exit 2**.

`--clean-owned` removes only run root with `OWNED.marker` + path guard (never Library/AppData/embedded).

## Native owner hook (must implement in app — not in R7)

```
--bench-mode --bench-url <url> --bench-accounts <N> --bench-output <jsonl> --data-root <owned>
Env: NATIVE_BENCH_TOKEN=native-compare-bench-v1
```

Emit JSONL (one object per line):

1. **`bench_ready`** — after **all** accounts loaded: `started_to_ready_ms`, `accounts[]` with `stored`, `cookie`, `tick`, `bg`, `visibility`, `attributed_pids[]` `{pid,kind}`
2. **`bench_sample`** (×30, ~1 Hz): `second`, `attributed` metrics, optional `unattributed_webkit` / `webview2_unattributed` **separate**
3. **`bench_done`** — normal shutdown only

**Mac:** WKWebView process attribution strict; if reparented WebKit PIDs not in closure, list under `unattributed_webkit` — **no winner claim**.
**Windows:** `CoreWebView2Environment.GetProcessInfos()` (and extended if available) for pid/kind; pair with `Get-Process` for whole-process RSS when closure proven.

**QA state only** for active-switch p50/p95 (no production page eval).

## Electron

- `prepareIsolatedElectronCopy` copies `embedded` → `$QA_ROOT/electron-isolated/` (no `node_modules`), patches `browser-test.cjs` hook only on copy.
- Run: `electron $COPY --self-test --bench-compare --data-root $owned` with env `BENCH_PROTOCOL_ENTRY`, `BENCH_FIXTURE_URL`, `BENCH_OUTPUT`, `BENCH_ACCOUNTS`.
- **backgroundThrottling:false** unchanged in baseline main (isolated copy inherits).

## Fairness metadata (manifest.json)

- `fixtureHtmlSha256`, `nativeExeSha256`, viewport, OS/arch, cache policy label, background policy.
- **Warm profile** reuses only its own implementation’s `data-{stack}-r{repeat}-c{count}` directory. Each implementation starts the cold pass with a separate new directory.
- Per-run `externalPidSeries` — 30×1s `ps` / PowerShell observations (RSS sum + raw rows; shared-page double-count noted).

Mac uses the exact Electron 2.4.15 source at f356ee93. Windows uses the Electron Windows candidate at 420e4c8. Both are exported from Git into a fresh run directory. The manifest records the chosen commit and archive hash. Electron uses each account’s fixture URL on its first navigation, then waits for all pages concurrently. The server counts initial page requests and rejects a run if the count differs from one per account. The parent measures elapsed time from spawn to complete readiness for both implementations. Driver timestamps are separate diagnostics.

## Attribution / analysis rules

- Save **raw pid observations** + derived RSS deltas; label **shared-page double-count** risk.
- Aggregate whole-process memory **only** if driver closure proven.
- **No cross-OS hardware winner**; no % claims without real samples.
- Errors/timeouts → nonzero exit; preserve `output/` for inspection; stop **verified PIDs** with normal quit — **no generic pkill**.

## Removed

- R1 null scaffold `runs.json` filler and comment-only `electron-memory-patch.diff` (replaced by executable coordinator + `patches/browser-test-bench-hook.md`).

## Gaps (honest)

- R9 adds the native launch adapters. See BENCH-DRIVER-R9.md for the ownership and runtime checks. No performance run has been accepted.
- Electron run requires `electron` / `ELECTRON_BIN` on CI host and `npm install` in isolated copy.
- **Not** Win10/11 or M2 user acceptance — server scripts only until Codex runs fixture acceptance then measurement.
