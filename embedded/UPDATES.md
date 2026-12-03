# 工作台更新发布约定

2.4.14 起内置更新入口。启动 12 秒后及每 6 小时检查一次，默认官网优先、GitHub 备用；用户可关闭自动检查，或固定来源。下载完成后由用户点「重启更新」。2.4.9 等旧版需要手动安装一次。

更新说明用发布专用 Ed25519 私钥签名，客户端只带公钥 `src/update-public-key.pem`；安装前核对包大小、SHA256、应用标识、版本及 macOS bundle 签名。当前应用为 ad-hoc 签名，不是 Apple Developer ID 公证。更新渠道签名与 Apple 签名是两个独立用途。

发布时运行 `node scripts/create-update-manifest.cjs ZIP VERSION PRIVATE_KEY_FILE OUTPUT`。私钥仅保存在发布者机器的受限目录，不能入库或打包。GitHub Release 必须同时包含 `update-macos-arm64.json`、手动安装用 `ZhijinhuaAIWorkbench-VERSION-macos-arm64.zip` 及自动更新用 `ZhijinhuaAIWorkbench-VERSION-update-macos-arm64.zip`（2.4.14仅一个ZIP）；官网同步相同字节到 `/updates/ai-workbench/macos-arm64.json` 和 既有下载限额网关 `/download/zhijinhua-ai-workbench-版本数字`，不公开静态 ZIP 绕过限额。

安装仅支持直接位于 `/Applications` 或当前用户 `~/Applications` 下、父目录可写的普通 app。下载暂存在同磁盘的私有目录。退出完成且登录资料保存成功才写退出回执；独立 helper 见到回执及原进程退出后取得每应用锁、重核旧版指纹，再以 rename 替换。中途失败恢复旧 app；完成后旧 app 保留在该暂存目录的 `previous.app`。用户资料目录始终原地保留。若新版启动后发现问题，正常退出新版，再用保留的旧 app 恢复应用本体。失败会尝试重新打开应用，并在下次启动提示原因和旧包位置。下载失败仅删除本次新建的暂存目录；准备好的安装内容在重启后复用，避免重复下载。解压及校验在异步子进程执行。若helper被强制终止而遗留更新锁，会明确报出锁路径，保留旧包和现场，须人工核清后恢复；不自动删除可能仍在使用的锁和历史回退包。不承诺检测所有启动后业务故障。

本版本未改久耐 GO/portal 的冻结接入，也未实现跨设备更新、Windows/Intel 包、第三方平台自动登录或积分领取。平台登录状态和页面操作由用户实际验收。

升级后若 macOS 要求访问应用的安全存储，请本人核对应用名称并决定授权；拒绝可能令网页无法读取原有登录态。应用本体替换不会删除账号资料。

2.4.15更名为「智进化 AI 聚合工作台」。外显名/CFBundleDisplayName与本机安装名更新，Electron internalName/productName及CFBundleName继续使用既有名称以保留macOS安全存储命名；BundleID和资料根不变。公开手动安装ZIP用新bundle根名；单独自动更新ZIP保持旧根名，兼容2.4.14已发布更新器的固定解包路径。更新包的官网slug使用版本数字后加00，两包的签名app内容必须逐文件一致；新CLI优先找新安装名，并保留两个旧名回退。参照Electron官方Keychain服务命名问题 https://github.com/electron/electron/issues/40430 ，仍须实际跨版本合成会话验收。
