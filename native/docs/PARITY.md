# PARITY — 原生对照版 vs Electron 420e4c8

状态图例：**impl**=代码已实现 | **test**=已有自动化且本环境跑过 | **unverified**=有测试/脚本但未在本机执行 | **partial**=部分行为 | **unsupported**=未实现或 API 阻塞

| # | 需求 | macOS | Windows | 验证命令 / 备注 |
|---|---|---|---|---|
| 1 | 单窗口、5+ 独立会话、平台筛选 | **impl R2** | impl R1 | mac: `run-integration-harness.sh`（M2，未在 Pro 跑） |
| 1 | 启动加载全部未隐藏账号 | **impl R2 synthetic** | partial R1 | mac 合成 loopback，非 synthetic 仍走真实 home URL |
| 1 | UUID 固定编号含隐藏、排序不重编号 | impl | impl | `StoreTests` / `AccountStoreTests`（mac unverified） |
| 1 | 安全 resume 路径 | impl | impl | `URLPolicyTests` |
| 2 | 编辑名称/备注/头像、平台默认图标 | partial | partial | 编辑对话框 impl；自动头像同步 **partial**（脚本已注入，CDN fetch **unverified**） |
| 2 | 手动资料同步、opt-out | partial | partial | `profile-scripts.json` + `AccountSession.runProfileScript`（未实测登录页） |
| 3 | 紧凑/展开侧栏、Refresh+More 底栏 | impl | impl | GUI **unverified** |
| 3 | 遮罩挡点击 | partial | partial | mac `overlayShield` impl；Win **partial**（无全局 modal 层） |
| 4 | 上下文菜单、移动、隐藏、删除确认 | partial | partial | mac 右键菜单 impl；长按/键盘手势 **partial** |
| 4 | 仅 datastore API 删除 | impl | partial | mac `WKWebsiteDataStore.remove`；Win 需补 Profile 删除 API |
| 5 | 启动打开未隐藏、后台不杀 | impl | impl | 切换不 pause；GUI **unverified** |
| 5 | 关闭钮最小化、普通退出 | impl | impl | `windowShouldClose` / `FormClosing` |
| 6 | 多标签/弹窗同窗 | partial | partial | `createWebViewWith` / `NewWindowRequested` impl；完整工具栏 **partial** |
| 6 | 导航/缩放/快捷键 | partial | partial | 系统 WebView 默认；显式工具栏 **unsupported** |
| 6 | 安全 URL 策略 | impl | impl | 单元测试 |
| 7 | 刷新全部打开页、合并 | impl | partial | mac coalesce impl；Win 无合并 **partial** |
| 7 | 定时刷新 0/15/30/60/1440 | impl | partial | mac Timer impl；Win UI 绑定 **unverified** |
| 7 | 11 主题持久化 | partial | partial | store 持久化 impl；WebView color scheme **unverified** |
| 8 | 离线帮助/教程 | partial | partial | 路径见 `assets-manifest.json`；内嵌打开 **partial** |
| 8 | 统一登录占位 | impl | impl | 菜单项禁用 |
| 9 | CLI + IPC | impl | impl | harness 脚本 **unverified** |
| 9 | 独立端点/版本 | impl | impl | `native-compare-v1` |
| 10 | 原生更新校验 | impl | impl | `UpdateVerifier` 单元测试 **unverified**；默认 channel **graceful fail** impl |
| 10 | 安装/回滚 | partial | partial | 接口设计+文档；生产安装 **unsupported** |

## CLI 对照

| 命令 | Electron | Native |
|---|---|---|
| `launch` | `coze-browser launch` | `zhijinhua-native-compare launch` |
| `endpoint` | Unix / pipe | 独立路径模式 |
| 退出码 0/1/2 | 是 | 是 |