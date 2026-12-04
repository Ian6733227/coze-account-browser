# Windows R4 — blocker fixes & remaining gaps

**Scope:** `native/windows/**` + this file. **Not compiled or executed on Pro.**

## R4 fixes (concrete blockers)

| # | Area | Change |
|---|------|--------|
| 1 | Add/edit | `AccountEditorDialog` with OK/Cancel, avatar pick/crop PNG, avatar mode, profile-name toggle; save errors surfaced |
| 2 | Clear/delete | `ClearDataAsync` / `DeleteAccountAsync` — await only, busy before confirm, no `GetAwaiter()` on UI from sync handlers |
| 3 | Self-test | Pipe I/O via `Task.Run`; page-ready poll; strict storage+cookie per account; harness fixture host + phases 0/1/2 cold restart |
| 4 | Chrome | `UiCatalog` ordered theme/platform; sidebar 49px compact; refresh/more in side footer only; avatars in `ImageList`; WebView2 preferred scheme |
| 5 | Tabs/WebView | `_isSelectedAccount` in layout; tab select/close; popup deferral + same-profile tab; download save picker; synthetic exact-origin gate |
| 6 | IPC/CLI | Unknown field reject (pipe); `SelectAccountAsync` + ready before snapshot; sidebar width; CLI `NATIVE_COMPARE_APP_EXE`, no self-launch |
| 7 | Bootstrap | Synthetic resume URL filter; external `fixture-base-url.marker`; pause exports `WebResume`; QA `GetProcessInfos` reflection |
| 8 | Updater | `NativeUpdatePipeline` download/hash/identity/lock/ready timeout rollback; `UpdateSyntheticQa` ephemeral keys in owned `.qa-update-*` only |
| 9 | Harness/tests | Assert JSON cases + exit codes; graceful fixture stop; `AccountStoreTests`, `ControlEndpointTests` |

## Changed files (Windows)

- **App:** `MainForm.cs`, `AccountWebSession.cs`, `AccountEditorDialog.cs`, `AvatarImageHelper.cs`, `UiCatalog.cs`, `FixtureNetworkGate.cs`, `SyntheticFixtureServer.cs`, `SyntheticFixtureRegistry.cs`, `SelfTestRunner.cs`, `LaunchOptions.cs`, `Program.cs`, `Resources/fixtures/platform-home.html`
- **Core:** `NativeCore.cs`, `ControlPipe.cs`, `NativeUpdatePipeline.cs`, `UpdateSyntheticQa.cs`, `ShutdownReceipt.cs`
- **Cli:** `Program.cs`
- **Scripts:** `integration-harness.ps1`
- **Tests:** `AccountStoreTests.cs`, `ControlEndpointTests.cs`

## Still not full Electron parity (explicit)

- File upload via `<input type=file>` not wired to `CoreWebView2.ShowSaveFileUI` / file picker API (download save dialog only).
- Long-press vs right-click parity incomplete; keyboard shortcut set partial (Ctrl+R/←/→ only).
- Profile avatar **URL** sync from page not implemented (name sync from synthetic `#profile-name` only).
- Help video asset not bundled; “统一登录” still disabled by design.
- Update **download from HTTP** exercised in unit pipeline only when CI provides loopback URL (self-test uses dir swap + production key negative check, not full signed download blob).
- `CreateCoreWebView2ControllerOptions` / `GetProcessInfos` API shape unverified until next Windows compile.
- Background throttling policy vs Electron not benchmarked (fixture records visibility/ticks/SSE only).

## Trust / release

- Production `update-public-key.pem` unchanged in source.
- QA keys generated only under owned temp dirs at runtime (`UpdateSyntheticQa`).
- `defaultChannelPublished` remains false; no real feed/install.