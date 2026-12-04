# Windows R3 — vertical slice gap report (candidate)

**Scope:** `native/windows/**` only (this round). **No tests executed** on Pro; Codex/Windows CI compiles and runs harness.

## CI compile fixes (run 47276323050)

| Area | Fix |
|------|-----|
| `UpdateVerifier.cs` | `new Ed25519Signer(); verifier.Init(false, key);` (BouncyCastle 2.7.0) |
| `ControlPipe.cs` | `NamedPipeServerStream` 8-arg ctor + `PipeOptions.Asynchronous \| PipeOptions.CurrentUserOnly`; client pipe matches |
| Navigation | No `IsLoading`; `AccountWebSession` tracks `NavigationStarting` / `NavigationCompleted` |
| NuGet | WebView2 **1.0.4370.26**, BouncyCastle **2.7.0**; per-project `packages.lock.json` in csproj (global lock removed from `Directory.Build.props`) |
| Trust | Embedded `update-public-key.pem` (production public key only) |

## Changed / added files (Windows)

- **Core:** `NativeCore.cs`, `ControlPipe.cs`, `ControlEndpointValidator.cs`, `UpdateVerifier.cs`, `UpdateNativeInstaller.cs`, `ShutdownReceipt.cs`, `ZhijinhuaNativeCompare.Core.csproj`
- **App:** `MainForm.cs`, `Program.cs`, `LaunchOptions.cs`, `AccountWebSession.cs`, `SyntheticFixtureServer.cs`, `SelfTestRunner.cs`, `HelpForm.cs`, `UpdateHelperEntry.cs`, `Resources/**`, `ZhijinhuaNativeCompare.App.csproj`
- **Cli:** `Program.cs` (launch/attach, endpoint version, `NATIVE_COMPARE_SYNTHETIC`)
- **Scripts:** `scripts/build.ps1` (per-run `dist/$DistId`), `scripts/integration-harness.ps1` (`--self-test` + marker, **no** `Stop-Process` success path)

## Implemented (vs R2 Mac list, Windows mapping)

- Multi-account bootstrap: non-hidden, non-paused accounts navigate to home (synthetic loopback fixture or production URL policy).
- WinForms shell: platform filter, add/edit, hide toggle, 11-theme combo, refresh interval, sidebar context menu, modal busy overlay on editors/confirms.
- IPC: pipe token + root digest + endpoint version; **all** control commands marshalled to UI thread via `Invoke`.
- Synthetic mode: `HttpListener` fixture + `platform-home.html` (localStorage/cookie/SSE/timer/visibility).
- Tray + X minimizes; exit via tray writes shutdown receipt on normal close path.
- CLI: launch/attach/status/switch/open/sidebar; rejects wrong endpoint version on attach.
- Updater: Ed25519 verify, helper plan install/rollback (`UpdateNativeInstaller`), `--update-helper` entry; runtime feed remains unpublished (`FeedPublished()` false).
- Self-test hook: `--self-test-root` requires `self-test.marker`; writes `self-test-results.json` (no claimed pass on Pro).

## Remaining gaps (honest)

- **Parity depth:** Sidebar reorder (drag), long-press, full keyboard shortcut matrix, tab strip close/select wiring, profile DOM sync + avatar picker UI, custom avatar files, video help asset — partial or missing.
- **WebView2:** Popup child routing is in-process tabs only; upload uses default download path, no full open-file panel parity; background throttling not disabled (document `visibilityState` + fixture SSE/timer only — compare policy vs Electron in bench, not proven here).
- **Updater:** No end-to-end UI download/stage/relaunch in app menu yet; self-test does **not** run synthetic 0.1.0→0.1.1 helper rollback; archive backup retention policy not exercised in harness.
- **Self-test:** No cold-restart pass, cookie isolation restart, CLI Unicode battery, updater tamper cases, or `GetProcessInfos` attribution in harness (only JSON snapshot from active views).
- **Production:** No real feed/install; synthetic harness must not call production platform URLs (enforced when `--synthetic` / self-test).
- **Build:** `dotnet` not run on Pro; first Windows compile may surface WebView2 API mismatches (e.g. `CreateCoreWebView2ControllerOptions` profile API).

## Out of scope (this round)

`native/macos/**`, `native/shared/**`, `native/bench/**`, other docs, `.github/workflows/*` — untouched per R3 boundary.