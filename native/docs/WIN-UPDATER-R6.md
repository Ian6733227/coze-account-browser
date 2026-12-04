# Windows native updater — R6 owned slice

**Scope:** listed Core/App test/harness files only. **Not built on Pro.** Compile pending on Windows CI.

## Fixed vs R4

| Issue | R6 behavior |
|-------|-------------|
| HTTP + redirects | Production: **HTTPS allowlist only**, `AllowAutoRedirect=false`, no cookies, exact `total == manifest.Size` |
| Caller host bypass | Removed; `UpdateQADownloadOrigin.FromOwnedMarker` for QA loopback only |
| Archive | ZipSlip/`..`/duplicate/symlink guard, uncompressed bomb cap, PE `MZ` + `app-identity.json` |
| Signing | Canonical **camelCase** manifest bytes; BouncyCastle **PEM/DER** Ed25519 |
| Fake dir swap | `ExecuteOutsideHelper`: fingerprint CAS, exclusive `CreateNew` lock, backup→target moves, **ready marker from new app only** |
| Self-wait bug | **Do not** call updater wait with `Environment.ProcessId` from in-process self-test — owner must **remove** `SyntheticUpdateCasesAsync` wait path (Codex-owned `SelfTestRunner`) |
| Receipt | JSON `ShutdownReceipt` — nonce, appId, dataRoot, owner SID, pid, startedAt, fresh `at`; all required |
| Helper | Copied **outside** target via `CopyHelperOutsideTarget`; spawned process `--update-helper <plan>` |

## Owner hooks (not edited in R6)

| Hook | Action |
|------|--------|
| `Program.cs` | Dispatch `--update-helper`, `--qa-old-app-shutdown`, `--qa-new-app-ready` → `UpdateHelperEntry` |
| Normal quit | `ShutdownReceiptWriter.Write(paths, nonce, startedAt:, appId:)` when update begins |
| Normal ready | On startup if env `NATIVE_UPDATE_READY_NONCE` / plan marker present → `UpdateReadyMarkerWriter.Write(...)` **once** |
| GUI update | After `checkAndStage`, `copyHelperOutsideTarget`, write plan JSON, **Start-Process helper** (not in-proc `ExecuteOutsideHelper`) |
| Self-test | Remove in-proc `UpdateNativeInstaller.WaitForShutdown` on current PID |

## Files

- Core: `UpdateVerifier.cs`, `NativeUpdatePipeline.cs`, `UpdateNativeInstaller.cs`, `UpdateSyntheticQa.cs`, `ShutdownReceipt.cs`
- App: `UpdateHelperEntry.cs`
- Tests: `UpdaterTests.cs`
- `scripts/updater-harness.ps1`

## Harness (outside process)

1. `dotnet test --filter UpdaterTests`
2. `dotnet publish` app to `$WorkRoot/dist/app`
3. Build fixture **0.1.0/0.1.1** dirs (copy published exe + `app-identity.json` `.qa.fixture`)
4. Old process: `--qa-old-app-shutdown plan.json` (writes receipt, patches `plan.pid`)
5. Helper exe outside target: `--update-helper plan.json`
6. New fixture: `--qa-new-app-ready` writes `update-ready.json` (production uses real startup hook)

**CI gap:** harness expects `expected-fingerprint.txt` from target fixture (export step on CI); exit `3` if missing.

## Gaps (honest)

- Production ready-marker wiring in `Program.cs` / startup **not** implemented (QA `--qa-new-app-ready` only in helper path when `plan.qaFixture=true`).
- Download E2E zip over loopback not in harness yet (unit tests cover zip/receipt/crypto).
- `defaultChannelPublished` remains false; no real feed/install.
- Server CI ≠ Win10/11 UAT.

## Trust

- Production verify uses embedded `update-public-key.pem` only.
- `UpdateSyntheticQa.GenerateEphemeralKeyPair()` for owned QA roots only; never committed private key.