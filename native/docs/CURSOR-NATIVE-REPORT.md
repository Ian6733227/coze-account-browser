# CURSOR-NATIVE-REPORT — COZE-NATIVE-COMPARE-20261204

## Summary

Delivered **two native comparison applications** under `native/` plus `native-compare` GitHub workflow. Electron `embedded/**` was read-only baseline. No git commits, no user data access, no GUI builds on Cursor Pro.

## Architecture

```mermaid
flowchart LR
  subgraph shared [native/shared]
    JSON[platforms themes IPC scripts]
  end
  subgraph mac [macOS SwiftPM]
    Core[NativeCompareCore]
    App[ZhijinhuaNativeCompare AppKit]
    CLI[zhijinhua-native-compare]
    Core --> App
    Core --> CLI
  end
  subgraph win [Windows net10]
    WCore[ZhijinhuaNativeCompare.Core]
    WApp[WinForms + WebView2]
    WCli[CLI]
    WCore --> WApp
    WCore --> WCli
  end
  JSON --> Core
  JSON --> WCore
```

- **Persistence**: `accounts.json` + `ui-state.json`（对齐 `embedded/src/store.cjs` 字段语义）
- **Isolation**: 每账号 `WKWebsiteDataStore(forIdentifier:)` / 共享 `CoreWebView2Environment` + `ProfileName=uuid`
- **IPC**: 认证 token + 独立 socket/pipe 命名；协议 v1 命令集与 `control.cjs` 一致
- **Updates**: 独立 `appId`、Ed25519 公钥、`defaultChannelPublished:false` 时 UI 明确提示未发布

## Commands run on Cursor Pro

| Command | Result |
|---|---|
| `node -e` 导出 platforms/themes/profile-scripts → `native/shared` | OK |
| `openssl genpkey` 生成 `update-native-public-key.pem`（测试用公钥） | OK |
| `node native/bench/run-bench.mjs` | OK（生成脚手架 JSON，非实测数据） |
| `swift build` / `swift test` | **未执行**（环境策略拒绝） |
| `dotnet` build/test | **未执行**（非 Windows + 未请求全量构建） |

## Changed / added paths (writer scope only)

- `.github/workflows/native-compare.yml`
- `native/**`（约 68 个文件：shared、macos、windows、bench、docs）

未修改：`embedded/**`、既有 `unit.yml` / `windows-build.yml`。

## Unsupported / partial / Codex follow-up

1. **编译验证**：M2 上 `swift build && swift test && ./packaging/build.sh`；Windows CI `dotnet restore` 生成/提交 `packages.lock.json` 并验证 WebView2 API（`CreateCoreWebView2ControllerOptions().ProfileName`）。
2. **WinForms UI 深度**：平台筛选器、完整工具栏、主题绘制到控件、定时刷新绑定、长按菜单、下载/上传 E2E。
3. **macOS UI 深度**：11 主题全套、平台 ALL 切换器、`WKWebView` 默认头像抓取（`fetch omit credentials`）、导航栏缩放。
4. **Profile 同步**：五平台 `profile-scripts.json` 已嵌入；需在合成 fixture 或用户首次登录后验收。
5. **更新安装**：签名校验已实现； detached install / rollback receipt **未实现**（需求允许“no production install now”）。
6. **Bench**：`run-bench.mjs` 仅 scaffolding；需在相同机器用 `electron-memory-patch.diff` 的隔离副本 + WebView2 `GetProcessInfos` 填实 JSON，**不得**编造 memory winner。
7. **图标**：Windows EXE 图标需在 `build.ps1` 中从 `embedded/assets` 生成 `.ico` 并 rcedit _stamp（参考 embedded `stamp-win-exe.cjs` 思路，写在 native 脚本内）。

## Runtime requirements

| OS | Requirement |
|---|---|
| macOS 14+ arm64 | Xcode/Swift 5.9+，WebKit， ad-hoc codesign |
| Windows 10/11 x64 | .NET 10 SDK，WebView2 Evergreen（或 CI 固定 runtime），自包含发布 |

## Validation playbook for Codex

1. macOS: `native/macos/scripts/run-integration-harness.sh`
2. Windows: `native/windows/scripts/integration-harness.ps1`
3. CI: push `native/**` 触发 `native-compare` workflow
4. 对照表：`native/docs/PARITY.md` 将 **unverified** 行在实测后改为 **test**
5. 五账号隔离：本地 `file://` 打开 `native/bench/fixtures/isolation-test.html?id=<uuid>`（每 profile 独立）

---
Implementer: Cursor (session COZE-NATIVE-COMPARE-20261204). Review/build: Codex.