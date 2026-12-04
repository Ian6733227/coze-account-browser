# R8 — native update check, preferences, testable flow

Independent App ID `cn.zhijinhua.workbench.nativecompare`; feeds in `native/shared/update-native-config.json` (embedded in both cores). **`defaultChannelPublished` remains `false`**: production GUI performs **zero network** until publish.

## Changed files

| Path | Role |
|------|------|
| `native/macos/Sources/NativeCompareCore/UpdateClient.swift` | Manifest check, preferences I/O, bounded production fetch, injected test transport |
| `native/macos/Sources/NativeCompareCore/UpdateVerifier.swift` | `validateNumericSemVer` for ordering |
| `native/macos/Sources/ZhijinhuaNativeCompareApp/MainWindowController.swift` | 软件更新 submenu, prefs persistence, launch/manual check UX |
| `native/macos/Tests/NativeCompareCoreTests/UpdaterTests.swift` | Pure client tests (unpublished, available/current, signature/origin/size/downgrade) |
| `native/windows/src/ZhijinhuaNativeCompare.Core/NativeUpdateClient.cs` | Windows parity for check + prefs + production HTTP limits |
| `native/windows/src/ZhijinhuaNativeCompare.App/MainForm.cs` | 软件更新 menu, launch/manual check UX |
| `native/windows/tests/ZhijinhuaNativeCompare.Core.Tests/UpdaterTests.cs` | Parity unit tests |
| `native/docs/UPDATE-CLIENT-R8.md` | This document |

**Not modified:** `embedded/**`, Electron feeds, `shared` asset payloads (config already native-only).

## Integrated vs missing

| Integrated (R8) | Missing (later slices) |
|-----------------|------------------------|
| `update-preferences.json` (`source`: auto/server/github, `automatic`) under data root | Download + stage (`NativeUpdateService` / `NativeUpdatePipeline`) from GUI |
| Fail-closed check when channel unpublished | Helper spawn, shutdown handshake, install plan write, relaunch |
| Signed envelope verify + semver compare (no downgrade offer) | Ready-marker wait + production helper handoff |
| Auto/server/GitHub manifest fetch with 64 KiB / 10 s / redirect caps | Flip `defaultChannelPublished` at release time (ops only) |
| UI: check, prefs, launch auto-check with non-blocking offer dialog | Package re-verification after download in production path |

Production helper entry points (`--update-helper`, QA harnesses) remain **unchanged**; R8 does not pass arbitrary plan paths from the menu.

## Test transport contract (CI only)

- **macOS:** `UpdateManifestTransport` + optional `UpdateTrustAnchor.qaEphemeral` passed only from unit tests.
- **Windows:** `IUpdateManifestTransport` + `qaPublicKeyPem` on `NativeUpdateClient.Check` — **only** from tests.
- No CLI flags or environment variables enable test hooks in production binaries.

## GitHub CI — exact commands (T19 / Codex)

Workflow: `.github/workflows/native-compare.yml`

**macOS job** (`working-directory: native/macos`):

```bash
swift test --jobs 2
swift build -c release --jobs 2
bash scripts/run-integration-harness.sh
```

**Windows job** (`working-directory: native/windows`):

```powershell
dotnet restore ZhijinhuaNativeCompare.sln --use-lock-file
dotnet build ZhijinhuaNativeCompare.sln -c Release --no-restore
dotnet test tests/ZhijinhuaNativeCompare.Core.Tests/ZhijinhuaNativeCompare.Core.Tests.csproj -c Release --no-build --logger "trx;LogFileName=core.trx"
./scripts/integration-harness.ps1
```

**Pure tests to confirm R8 behavior** (included in `swift test` / `dotnet test` above):

- `Unpublished_channel` / `testUnpublishedChannelSkipsNetwork` — no fetch when unpublished
- `Manifest_check_available_current_and_guards` / `testManifestCheckAvailableAndCurrent` — signed newer vs current
- Invalid signature, rejected production URL, oversized body, downgrade → current or error

## Feed configuration (contracts only)

- Server: `https://soft.jiunai.tech/updates/zhijinhua-native-compare/{macos-arm64,windows-x64}.json`
- GitHub uses the pinned repository’s `releases/latest/download/` path for the native manifest asset and validates each redirect.
- Download URL allowlist matches R5/R6 installer rules (no loopback at runtime).