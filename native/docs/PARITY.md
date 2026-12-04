# 功能对照当前入口

唯一当前逐项表为 [FEATURE-COMPARISON.md](FEATURE-COMPARISON.md)。旧R1/R2/R3作者报告保留作历史，不是当前验收表。

原生当前仍是隔离候选，未替换现版、未发布。Mac WKWebView最低macOS14；原Electron支持macOS13，此项是明确兼容代价，不能静默降最低版本数字。

更新器当前均为候选工程：原生公开通道未发布，签名验证、纯单测、helper源码和脚本存在，不能当成outside-helper升级/重开/回退已通过。完整功能门尚未关闭，不运行性能比较。

CLI对照修正：两端后继WIP恢复显式 --json 支持、timeout边界、缺参/未知命令/多余词/sidebar严格解析，并保留失败退出1、参数错误退出2；须以新CI和实际可执行CLI测试验收。双击应与现版一样打开账号操作菜单，直接编辑旧行为正在修正。
