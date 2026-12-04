# Windows 便携版（候选）

## 资料目录

- 默认：`%APPDATA%\CozeAccountsBrowser`（与 CLI `--data-root` 默认一致）
- **不会**从 macOS 拷贝或迁移任何真实登录资料；Windows 需在各平台网页单独登录。
- 路径含中文或空格时已按 Unicode 路径设计；请在 `%TEMP%` 下用合成目录做验收。

## 便携 ZIP

在 **Windows x64** 上：

```powershell
cd embedded
npm ci --ignore-scripts
node node_modules/electron/install.js
node scripts/package-win.cjs
```

产物：

- `embedded/dist/智进化 AI 聚合工作台-2.4.15-windows-x64.zip` — 用户便携包（含 `CozeAccountBrowser.exe` 与 Electron 运行时）
- `embedded/dist/ZhijinhuaAIWorkbench-2.4.15-update-windows-x64.zip` — 待发布的更新候选包（根目录为 `智进化 AI 聚合工作台/`）
- 更新元数据文件名：`update-windows-x64.json`（官网 feed：`https://soft.jiunai.tech/updates/ai-workbench/windows-x64.json`）

## CLI

```cmd
cd 智进化 AI 聚合工作台\resources\app\bin
coze-browser.cmd launch
coze-browser.cmd accounts --data-root "%APPDATA%\CozeAccountsBrowser"
```

或使用 `coze-browser.ps1`。均通过 `ELECTRON_RUN_AS_NODE=1` 调用捆绑的 `CozeAccountBrowser.exe`，**不需要**全局 Node。

本机 IPC：**命名管道** `\\.\pipe\coze-browser-<用户标记>-<资料目录摘要>`，控制元数据在 `%LOCALAPPDATA%\CozeAccountsBrowser\control\`。

Windows 使用 SID 与目录 DACL 校验权限；POSIX 的 0600/0700 位不作为 Windows 安全判断。控制目录要求精确的当前用户 SID。只读配置诊断另兼容提升权限管理员创建的 Administrators 归属文件，不改变控制目录规则。

## 自动更新（Windows）

- Windows 正式更新通道尚未发布；此代码只作为候选验证，不修改现有 Mac 通道。

- 仅消费 `platform: win32`、`arch: x64` 的签名清单；**不会**安装 macOS 包。
- 退出确认与 Ed25519 / SHA256 / 尺寸校验与 macOS 一致。
- 独立引导进程在 `%LOCALAPPDATA%\CozeAccountsBrowser\UpdateBootstrap\` 运行，避免从应用目录内启动 helper 导致 exe 被锁无法替换。
- 失败时保留 `previous` 目录作回退；与 macOS 的 `previous.app` 对应。

## 原生验收（Codex / CI）

```powershell
cd embedded
node --test test/*.test.cjs
node scripts/package-win.cjs
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/windows-native-check.ps1
```

清理：仅删除脚本创建的 `%TEMP%\coze-win-accept-*` 与本地 `embedded/dist`（如需要）。

**说明：** `update-win-sim.test.cjs` 仅在 Windows 执行，Mac 会明确跳过；它用合成密钥和测试程序验证压缩包篡改拒绝、替换与回退。Wine 不构成 Windows 验收。
## 后续正式发版准备（本候选未执行）

发布者可使用现有离线签名工具的 `windows-x64` 参数生成独立的 `update-windows-x64.json`。私钥不随程序分发。Windows 元数据默认指向自己的 GitHub Windows 更新 ZIP；官网 Windows feed 尚未上线，不借用 Mac 的下载路径。正式发布需要另行完成发版流程，当前分支和 CI 产物不代表已上架。
