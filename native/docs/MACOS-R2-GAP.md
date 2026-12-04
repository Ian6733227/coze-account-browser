# macOS R2 — changed files & gaps (Cursor; not run on Pro)

## Changed / added (macOS vertical slice)

- `native/macos/Sources/NativeCompareCore/*` — UIState pause/resume/webResume, JSON snap encoding, endpoint auth, shutdown receipt, `UpdateNativeInstaller`, production `update-public-key.pem`
- `native/macos/Sources/ZhijinhuaNativeCompareApp/*` — full chrome, synthetic loopback server, multi-account load, self-test runner, help bundle, update-helper entry, modal shield
- `native/macos/Sources/ZhijinhuaNativeCompareCLI/main.swift` — launch attach + synthetic flag
- `native/macos/packaging/build.sh` — per-run `dist/$RUN_ID`, resource bundles, strict codesign
- `native/macos/scripts/run-integration-harness.sh` — `--self-test --synthetic` driver
- `native/shared/update-native-config.json` — trust anchor resource name
- `native/shared/update-public-key.pem` — copy of `embedded/src/update-public-key.pem`

## Verified on Pro

None (no `swift build`/`test` per task).

## Remaining gaps for M2 Codex

| Area | Status |
|------|--------|
| Custom avatar crop 128px PNG + approved CDN fetch | **partial** — editor lacks full avatar pipeline; sync uses fixture/synthetic |
| Long-press sidebar gesture | **unsupported** — right/double-click + menu only |
| WKDownload full UI destination picker (non-synthetic) | **partial** — temp path default; user panel in production |
| Native updater end-to-end install in self-test | **partial** — plan/helper code present; self-test only writes QA envelope |
| Background semantic parity vs Electron | **documented** — fixture records `__bgEvents`/`visibilityState`; no SPI throttle disable |
| Compiler/SDK API drift | **unverified** — `underPageBackgroundColor`, WKDownload hooks |

## Windows

Unchanged this round — still **R1 scaffold**; parity table Windows column honest.