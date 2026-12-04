# R9 — native bench driver + QA launch adapters

**Scope:** `native/bench/lib/*launch*`, `native/bench/lib/bench-driver-contract.mjs`, `native/bench/lib/native-runner.mjs`, macOS `BenchDriver.swift`, Windows `BenchDriver.cs` / `BenchLaunchGuard.cs`. **No benchmark execution in this task.**

## Harness → native CLI

```
--bench-mode --bench-url <loopback> --bench-accounts <0|1|5|10> --bench-output <jsonl> --data-root <owned>
Env: NATIVE_BENCH_TOKEN=native-compare-bench-v1
```

`native-runner.mjs` validates **before** writing `bench.marker` or spawning:

| Check | macOS | Windows |
|-------|-------|---------|
| Owned data root | `assertOwnedRoot` (`OWNED.marker` + `ownership-manifest.json`, kind `bench-data`) | same + `qa-launch-win32` body check |
| QA executable | `qa-launch-darwin.mjs`: `.app` with `CFBundleIdentifier` prefix `cn.zhijinhua.workbench.nativecompare.qa.` | `resolveWin32QaBenchExecutable`: exact published native EXE and its isolated `dist/*/ownership-manifest.json` (`native-comparison-build`) |
| Token / URL / counts | `bench-driver-contract.mjs` | same |

Parent coordinator timing (`performance.now()` spawn → `bench_ready`) remains **separate** from driver `started_to_ready_ms` (monotonic uptime).

## First navigation

Per open account, **one** load to:

`{bench-url}bench/home?account={uuid-lowercase}`

No warm resume tabs in bench mode; normal account session / WebView2 profile / `WKWebsiteDataStore(forIdentifier:)` unchanged.

## JSONL (driver)

1. `bench_ready` — all accounts: `stored`, `cookie`, `tick`, `bg`, `visibility`, `ready`, `attributed_pids` (main only on Mac)
2. `bench_sample` ×30 @1 Hz — per-page telemetry; **Mac** `unattributed_webkit` records the WebKit process attribution gap; **Windows** `webview2` from `GetProcessInfos()` when available
3. `bench_done` — normal app quit after sampling

Mac **does not** claim main-process RSS includes WebKit. Metrics unavailable → explicit fields / notes, not fabricated numbers.

## Fail-closed

- Partial or invalid `--bench-mode` → **exit 2**, no daily app path (macOS `main.swift` + `AppDelegate`; Windows `BenchLaunchGuard` + `Program.cs`).
- Missing functional acceptance report → `run-bench.mjs` still **exit 2** (unchanged R7 gate).

## Outstanding / owner review

| Item | Status |
|------|--------|
| Functional parity JSON before any measurement | Harness gate only — **not** satisfied by this doc |
| Mac WebKit PID attribution closure | Listed separately; no winner claims without closure |
| Viewport configuration on each host | Page viewport dimensions are measured and compared. A mismatched pair cannot qualify. |
| Codex build + on-device acceptance | Canonical owner |
| Run `node run-bench.mjs` on hardware | Explicitly out of scope for R9 source prep |

See also `native/docs/BENCH-R7.md`.
Both native executables require an owned profile root and a fresh JSONL path directly under it. Windows stores WebView2 state in a separate `state` child, with the ordinary account directory guard unchanged. The runner marks a pair ineligible when the actual viewport or background activity differs, or it cannot attribute all relevant PIDs.
