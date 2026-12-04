# CURSOR-WINDOWS-REPORT — R2

**Baseline:** `f356ee93afc38b3455de0880b0f32a55fd83fc8e` (2.4.15)
**Implementer:** Cursor Agent (Composer)

## R2 fixes (blockers addressed)

| # | Item | Change |
|---|------|--------|
| 1 | Helper CLI fail-open | `update-helper.cjs` implements `runCli()`; darwin/win modules export only APIs; regression `test/update-helper-cli.test.cjs` spawns real entry |
| 2 | Bootstrap outside target | `update-bootstrap.cjs` copies runtime (no `resources/app`) to `%LOCALAPPDATA%\CozeAccountsBrowser\UpdateBootstrap\run-*`; helper spawned from copied `CozeAccountBrowser.exe`, `cwd=work`; `reopen()` uses detached `spawn` + `unref` |
| 3 | Private IPC | Per-endpoint random `token` in `endpoint.json` (wx/0600); requests require `auth`; fail on wrong/missing auth; stale marker removed only when probe dead |
| 4 | Mac IPC regression | `ensureControlDirectory` checks before chmod; no recursive adopt; `attachServer` uses mutable `state.queue` awaited on close; tests for symlink + delayed dispatch |
| 5 | Linux CI import | `tryRuntimeIdentity()` / `DARWIN_ARM64`; `Updater` uses `manifestExpect`; no module-load throw in `updater.cjs` |
| 6 | Windows CI Electron | `node node_modules/electron/install.js` after `npm ci --ignore-scripts`; pinned action SHAs; `contents: read`; Node 24; `test/*.test.cjs` glob |
| 7 | Branding | `build-ico.cjs` + `rcedit@4.0.1` + `stamp-win-exe.cjs`; exact FileVersion match in `package-win.cjs`; PE machine `0x8664` check |
| 8 | CLI launchers | `launcher-resolve.cjs`; `bin` → `../../../` portable; CMD preserves exit code; PS1 restores caller `ELECTRON_RUN_AS_NODE` |
| 9 | Native harness | `windows-native-check.cjs` checks every step exit; `--windows-packaged-acceptance` with live control + CLI (no `--no-control`) |
| 10 | Win bundle verify | `package-content-manifest.json` + `verifyManifestTree` + `verifyPeX64`; symlink/traversal rejected |

## Tests run (macOS host)

```bash
cd embedded && node --test test/*.test.cjs
```

**Result:** 100 passed, 0 failed, 1 skipped (`update-win-sim` full install on non-win32).

## Native Windows (Codex)

```powershell
cd embedded
npm ci --ignore-scripts
node node_modules/electron/install.js
node --test "test/*.test.cjs"
node scripts/package-win.cjs
node scripts/windows-native-check.cjs
```

## Remaining gaps (honest)

- **Named-pipe DACL:** Auth is shared-secret + user-writable marker under `%LOCALAPPDATA%`; not a kernel DACL proof of CurrentUser-only pipe ACL.
- **Windows GUI acceptance:** Cookie/localStorage 5+ session cold-restart, update reject/rollback E2E — partially covered by `windows-packaged-acceptance`; full update E2E still Codex on hardware.
- **Authenticode:** Portable EXE remains unsigned (SmartScreen expected).
- **rcedit:** Resolved on Windows CI only (`npm ci` + install.js); not executed on macOS Pro host.

## Dependencies added

| Package | Version | Why |
|---------|---------|-----|
| `rcedit` | 4.0.1 (dev) | Deterministic PE icon/version/resource stamping on Windows package |
| `electron` | 44.5.1 (unchanged) | Bundled runtime |

## Codex review after Cursor R2

R2 is implementer output, not final acceptance. Codex corrected PE version-field casing and runtime stamping, helper dependency closure, PowerShell Unicode/path quoting, Linux shared-temp parent handling, offline CLI launch, and ICO source sizing. Windows endpoint directories now use a protected current-user ACL plus per-server authentication; Windows staging checks bind its manifest back to the Ed25519-verified ZIP and recheck before install. The native update test uses synthetic keys and private new directories. Actual test status is recorded in the task evidence/CI, not inferred from Cursor's pass count. No release, real-account login or Windows certificate purchase is included.
