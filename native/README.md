# 智进化 AI 聚合工作台 · 原生对照版

独立于 Electron `embedded/**` 的原生实现（macOS SwiftPM + Windows WinForms/WebView2），用于对照验证，不读取、不迁移旧版登录资料。

## 边界

| 项 | 原生对照版 | Electron 基线 |
|---|---|---|
| 资料目录 macOS | `~/Library/Application Support/ZhijinhuaWorkbenchNativeCompare` | `CozeAccountsBrowser` |
| 资料目录 Windows | `%APPDATA%\ZhijinhuaWorkbenchNativeCompare` | `CozeAccountsBrowser` |
| Bundle / AppId | `cn.zhijinhua.workbench.nativecompare` | `cn.local.cozeaccounts.browser` |
| IPC 端点 | `zhijinhua-native-compare-*` | `coze-browser-*` |
| 最低 macOS | **14.0 (arm64)** | 13+ (Electron) |

## 目录

- `shared/` — 五平台、`themes.json`（11 主题）、`profile-scripts.json`、IPC/更新配置
- `macos/` — SwiftPM 应用、`zhijinhua-native-compare` CLI、单元测试、打包脚本
- `windows/` — .NET 10 WinForms + WebView2、`zhijinhua-native-compare.exe` CLI、xUnit
- `bench/` — 对照基准脚手架（不在本机 Pro 上跑 GUI）
- `docs/` — `PARITY.md`、`TESTING.md`、`DATA-SAFETY.md`、`CURSOR-NATIVE-REPORT.md`

## 构建（由 Codex / CI 执行）

### macOS (M2)

```bash
cd native/macos
swift test
./packaging/build.sh
./scripts/run-integration-harness.sh
```

产物：`native/macos/dist/智进化 AI 聚合工作台 · 原生对照版.app`（**不要**安装到 `/Applications`）。

### Windows

```powershell
cd native/windows
.\scripts\build.ps1
.\scripts\integration-harness.ps1
```

依赖：**Microsoft.Web.WebView2 1.0.4370.26**、**BouncyCastle.Cryptography 2.7.0**（`Directory.Build.props` + lockfile）。

WebView2：优先系统 Evergreen；缺失时应用内提示官方安装页，不静默安装。

## CLI

```bash
# macOS（应用包内或 .build/release）
zhijinhua-native-compare --data-root /path/to/qa/root status
zhijinhua-native-compare endpoint
```

```powershell
zhijinhua-native-compare.exe --data-root $env:TEMP\native-qa status
```

协议见 `shared/ipc-spec.json` 与 `CONTROL-CLI.md`（行为对齐，端点不同）。

## 测试数据

仅使用每轮生成的 QA `data-root`、合成 `WKWebsiteDataStore` / WebView2 `ProfileName` UUID。不碰真实平台登录、不导航生产站点。详见 `docs/DATA-SAFETY.md`。