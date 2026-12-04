# DATA-SAFETY — 原生对照版

## 隔离原则

1. **独立资料根**：`native-candidate-root.json` 标记 `appId=cn.zhijinhua.workbench.nativecompare`；禁止 `--data-root` 指向 Electron 默认目录或符号链接。
2. **无迁移**：不读取 Keychain、LevelDB、`accounts.json`、cookie、localStorage、Electron `Sessions`。
3. **删除范围**：仅 `WKWebsiteDataStore.remove(forIdentifier:)` / WebView2 Profile API + 账号条目录；禁止 `rm -rf` 父级 `Library`/`AppData`。
4. **测试清理**：集成测试只删除 `ownership-manifest.json` 中列出的当轮临时目录与 pidfile 对应进程。

## 删除失败

账号清除失败时保留 `accounts.json` 条目，便于用户重试；不会波及其他账号或旧版 Electron 数据。

## 控制通道

- macOS：Unix socket `0600`，目录 `0700`，请求需 `endpoint.json` token。
- Windows：Named Pipe（`CurrentUserOnly`），同用户 token 校验。
- 无 TCP、无登录数据导出命令。