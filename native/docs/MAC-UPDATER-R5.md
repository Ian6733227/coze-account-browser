# macOS native updater — R5 owned slice

**Written in R5:** verifier, download/stage, installer/helper, shutdown receipt, QA helpers, unit tests, harness script. **Not built on Pro.**

## Pipeline summary

1. **Verify** — Ed25519 (CryptoKit) over manifest JSON; production PEM from `update-public-key.pem`; strict schema/appId/darwin/arm64/numeric semver/64-hex SHA/size; production HTTPS allowlist only (`UpdateVerifier.allowsRuntimeDownloadURL`).
2. **Download** — `NativeUpdateService.checkAndStage` async URLSession, no cookies, size+SHA, reject redirects; QA loopback only with `UpdateQADownloadContract` + `.qaEphemeral` trust (never from feed).
3. **Archive** — `/usr/bin/zipinfo` list guard (`..`, absolute, single `.app`); `/usr/bin/ditto -x -k` into fresh UUID stage; bundle + arm64 `file` + `codesign --verify --deep --strict` (ad-hoc reported, not trusted as Developer ID).
4. **Install** — `UpdateInstallPlan` path contract (`/Applications`, `~/Applications`, or owned `.qa.` bundle under fresh root + marker); `O_CREAT|O_EXCL` lock; CAS fingerprint (dev/ino/version/exec/key/size); backup move → incoming move; ready marker JSON; rollback moves failed app to quarantine under owned run root (no backup/user data delete).
5. **Shutdown** — JSON `ShutdownReceipt` (`nonce`, `dataRoot`, optional `pid`, `owner`, `startedAt`); `waitForShutdown` parses JSON + ESRCH-only process gone.

## Owner integration hooks (not edited in R5)

| Hook | Where (owner) | R5 expectation |
|------|----------------|----------------|
| Shutdown receipt | `AppDelegate` / `AppRuntime` | Keep `ShutdownReceiptWriter.write(paths:nonce:)`; **optional** `pid:`, `startedAt:` when update begins |
| Stage + download | GUI “检查更新” / controller | Call `await NativeUpdateService.checkAndStage(...)`; do **not** write manifest-only |
| Helper copy **before quit** | Before spawning helper | `NativeUpdateService.copyHelperExecutable(from:to:)` outside target `.app` |
| Helper plan | Same | `prepareHelperPlan(... helperPath:, readyMarker:, lockPath:, quarantineRoot:, shutdownStartedAt:)` |
| Launch helper | `main.swift` `--update-helper` | Already routes to `UpdateHelperCLI`; now uses `UpdateNativeInstaller.execute` |
| Feed gate | UI | `UpdateVerifier.checkFeedPublished` — keep channel unpublished |

## Files touched (R5 only)

- `UpdateVerifier.swift`, `NativeUpdateService.swift`, `UpdateNativeInstaller.swift`, `ShutdownReceipt.swift`
- `UpdateHelperCLI.swift`, `UpdateSyntheticQA.swift`
- `UpdaterTests.swift`, `scripts/updater-harness.sh`

## Gaps / CI follow-up

- **E2E harness** script runs `UpdaterTests` + prepares owned root; **does not** yet build/sign zip fixtures or drive helper as separate process (owner `packaging/build.sh` + loopback server).
- **GUI slot**: no `checkAndStage` / helper spawn wired in `MainWindowController` (owner).
- **Ready marker wait**: `execute` writes ready marker post-install but does not block on app acknowledging; optional bounded `WaitReadyOrRollback` can be added when GUI reports ready.
- **`install(plan:bundleId:)`** delegates to `execute` + `AppIdentity.load()` for backward compatibility.
- **Codesign** on candidate builds may be ad-hoc; pipeline logs and continues verification but does not equate to Developer ID.

## Trust

- No private keys in repo; `UpdateSyntheticQA.generateKeypair()` ephemeral at harness runtime only.
- Production trust anchor remains tracked **public** PEM only.