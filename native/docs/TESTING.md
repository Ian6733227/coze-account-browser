# TESTING

## 在本仓库已运行的检查（Cursor Pro）

| 命令 | 结果 |
|---|---|
| `node` 导出 `native/shared/*.json` | **已运行**，成功 |
| `swift build` / `swift test` | **未运行**（沙箱/策略阻止 GUI 工具链执行；留给 M2） |
| `dotnet test` / Windows GUI | **未运行**（非 Windows 主机；留给 `native-compare` CI + Codex） |

## 单元测试

| 平台 | 命令 | 覆盖 |
|---|---|---|
| macOS | `cd native/macos && swift test` | `URLPolicy`, `AccountStore` 固定编号 |
| Windows | `cd native/windows && dotnet test` | `URLPolicy` |

## 集成 harness（合成根）

| 平台 | 命令 |
|---|---|
| macOS | `native/macos/scripts/run-integration-harness.sh` |
| Windows | `native/windows/scripts/integration-harness.ps1` |

验证：启动、`status`/`accounts` CLI、独立 data-root、pidfile。

## 待 Codex / CI 补全（未验证）

- 5 账号 cookie/localStorage 隔离（合成 HTML fixture 导航）
- 冷启动、重排、隐藏、删除取消/失败恢复
- 弹窗 opener/session、上传/下载对话框
- 刷新合并、定时刷新、11 主题 UI
- 更新签名篡改/回滚演练（`native/bench/fixtures/update-signing.mjs`）
- Electron 同机对照：`native/bench/run-bench.mjs` 产出 JSON（当前为脚手架）

## CI

`.github/workflows/native-compare.yml`：Windows 单元测试 + 构建 + 合成 harness + Electron `control.test.cjs` 对照；`if: always()` 上传产物。