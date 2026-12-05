# 原生对照版逐项功能验收表

任务 COZE-NATIVE-COMPARE-20261204 / T19 / Issue10。Mac Electron 基线为 2.4.15 / f356ee93，Windows Electron 基线为 420e4c8 / PR9。Windows 运行证据来自 Server CI，Win10/11 真人设备验收待做。原生双端合成回归通过 f26ca38，后续变更按各自提交与 CI 记录验收。原生 Mac 最低 macOS 14，Mac Electron 支持 macOS 13。两端候选各用独立资料目录。首次真实登录由本人完成。

此表区分“源码有入口”和“运行通过”。**没有原生运行证据的格子一律待验，不能继承Electron测试PASS。** 所有差项关闭后才允许启动性能比较；运行失败先修复，不能靠减少账号、隐藏后台工作、跳过更新器等办法进入性能阶段。

证据索引：Electron `embedded/src/main.cjs`、`browser.cjs`、`store.cjs`、`control*.cjs`、`identity.cjs`、`updater*.cjs` 与 `embedded/ui/app.js`；Mac原生 `native/macos/Sources/{NativeCompareCore,ZhijinhuaNativeCompareApp}`；Windows原生 `native/windows/src/{ZhijinhuaNativeCompare.Core,ZhijinhuaNativeCompare.App}`。详细测试输入与结果放原任务记录，模型报告只算作者自述。

| 功能/用户入口与数据 | Mac现版 / Win Electron候选 | Mac原生源码与差项 | Win原生源码与差项 | 原生验收证据/结论 |
|---|---|---|---|---|
| 平台选择：全部/扣子/豆包/WorkBuddy/Aily/Qwenwork | 原有平台菜单、独立账号 | 原生PopUp/添加对话框已有 | 原生ComboBox/编辑器已有 | 待逐项运行；五平台真登录本人验 |
| 同平台5个以上独立账号、Cookie与存储 | session partition隔离 | WKWebsiteDataStore独立UUID | WebView2独立ProfileName | 988a5fb 的两端同源隔离与冷重启通过，真实平台会话待验 |
| 单窗口切换，其他账号真实后台运行 | WebContentsView/backgroundThrottling:false | 全部非隐藏非暂停账号启动导航；WebKit后台节流无法承诺等同 | 全部启动导航；WebView2状态待验 | 合成短时后台 SSE 和计时均通过。Mac 4/4，Windows 6/6。长时真实任务和内存暂待 |
| 点击关闭/未打开账号重新打开 | 原行点击打开 | select+ensurePrimaryLoaded | SelectAccountAsync+EnsurePrimary | 首次和暂停恢复通过，关闭最后页等其他交互待验 |
| 启动自动打开与恢复选中 | 原有 | 启动bootstrap、保存UI/页签；原生会话持久化待证 | 启动bootstrap/UiState；待证 | 988a5fb 多账号自动加载与存储恢复通过，选中与页签恢复还需逐项复验 |
| 稳定编号与头像默认图标 | 每行含编号/平台默认图 | 原生图片+编号，已从重排解耦 | 原生ImageList/平台图片 | 待筛选/排序/新增删除后的界面证据 |
| 自定义名称、备注、网页昵称开关 | 编辑器 | NSAlert编辑器与Store | AccountEditorDialog | Mac 手动名、备注、头像保存及平台图标恢复已验。两端编辑对话框取消与失败待验 |
| 自动昵称与头像 | 现有固定profile reader、头像策略 | fixed reader+callAsyncJavaScript+独立头像下载 | fixed reader+WebMessage结果桥+独立头像下载 | cabd0a0 双端五平台合成昵称自动同步通过，头像与真实站待验 |
| 自定义头像/裁剪/恢复默认 | 现有 | 原生选图、方形PNG；默认/同步模式界面需继续对照 | 原生选图方形PNG/模式 | 待大图/损坏图/取消/默认图/同步优先级 |
| 全部平台/单平台排序、隐藏/显示隐藏 | 原有菜单 | 原生右键上移/下移/隐藏+More显示 | 原生菜单+排序/隐藏 | c9f688c 两端实际重新载入已保存顺序、编号保持、隐藏保留网页已验。平台筛选边界待扩展 |
| 右键/双击/长按/键盘操作 | 原有pointer/context事件 | AccountTableView右键/双击/长按/Control-Space | 右键/双击/长按及键盘入口已有 | 两端均已补入口，真实原生输入仍待验证 |
| 暂停页面释放资源、重开保留登录 | 原有 | 释放WebView、保留UUID；暂停页签恢复仍需对照 | 释放WebView、保留Profile；暂停恢复需验 | 988a5fb 双端释放测试网页并读回先前数据通过，暂停副页状态仍待对照 |
| 仅清除登录资料：具名确认/取消 | 原有 | 按独立 UUID 清除 WebKit 数据，异步核对记录与 Cookie | 精确Profile.ClearBrowsingDataAsync异步 | 两端实际清除目标测试页并保留邻账号，原生确认与失败路径待验 |
| 删除账号并清除登录资料 | 本人指定“移除且清除” | 清除成功后移除；下一选中/最后账号 | 异步清除后移除 | c9f688c 两端确认后的目标清除和条目移除已验。未开、取消、失败和最后账号待扩展 |
| 附加页签打开、选中、关闭、恢复 | 原有 | WK额外WebView/Segment与Cmd-W | WebView2 Tabs/上下文关闭 | 双端合成弹窗创建、选中与关闭路径覆盖，独立会话恢复待扩展 |
| 登录/授权弹窗保持opener和同账号 | 现有专门处理 | 使用WK传入configuration，待真实夹具 | WebView2 deferral 将同资料容器的子 WebView 绑定为 NewWindow | 988a5fb 双端同源合成弹窗保有 opener 和独立资料，真实 OAuth 仍待本人验 |
| 上传文件/下载保存/取消 | 原有 | WKOpenPanel/Download委托；需完整响应下载和夹具 | 默认上传/原生保存；自检上传未接 | cabd0a0 双端响应头下载及文件字节通过。上传、用户原生选择器及取消待验 |
| 当前页刷新、后退/前进、首页、缩放 | “网页”菜单和快捷键，首页有菜单入口 | AppKit 菜单和 WKWebView | 更多 → 当前网页，WebView2 和 WinForms 分发快捷键；首页使用 Alt+Home，Ctrl+Home 留给网页编辑 | Windows 程序化快捷键分发和实际导航纳入打包合成回归；有焦点的物理按键仍需实际桌面验证 |
| 一键刷新全部已运行账号及副页 | 原有刷新按钮+合并策略 | 左栏小刷新、异步合并 | 左栏刷新、遍历Tabs | cabd0a0 两端全部主页面实际重新加载通过，副页及明确跳过条件待验 |
| 定时刷新关/15/30/60/1440分钟 | 原有右键刷新菜单 | 更多子菜单、持久化、重设计时器 | 更多子菜单、持久化、重设计时器 | f26ca38 双端确认保存 15 分钟设置，并用缩短的间隔触发实际计时回调 |
| 11个主题、网页明暗偏好 | 原有 | More主题/NSAppearance | native主题/PreferredColorScheme | c9f688c 双端深色主题实际渲染、持久化已验。全部配色可读性待扩展 |
| 收起侧栏、底部紧凑且无整页状态栏 | 左栏收起 76 CSS px | NSStackView 折叠宽度 76 pt | WinForms 折叠分栏宽度 76 个布局单位，滚动条预留 | c130efe 两端打包 CLI 可收起和展开。960、1100、1440 窗宽的两种模式纳入打包几何检查；高 DPI 肉眼验收仍待做 |
| X最小化，正常退出保存 | 现版无每次退出确认 | windowShouldClose miniaturize；退出写receipt | 用户关闭隐藏到托盘；退出保存失败要拦截 | c9f688c 两端实际窗口关闭及恢复、合成资料冷重启已验 |
| 模态编辑/帮助/确认保护，CLI忙拒绝 | 原有overlay/UI_BUSY | 模态shield与主线程串行IPC | UI overlay与异步TCS IPC | 988a5fb 的人为置忙 IPC 拒绝和只读通过，真实菜单与窗口联动待验 |
| 离线帮助/教程视频，低打扰品牌入口 | 原包帮助、视频、工具链接 | 打包资源/help窗口；部分工具入口待齐 | 原生有帮助与视频菜单、打包资源 | c9f688c 双端实际加载本地帮助及视频控件。完整视频播放待验 |
| CLI启动/附着/账号/状态/切换/打开/侧栏 | 原有直接本地IPC | Unix socket、身份/权限/字段校验 | CurrentUserOnly pipe+root/SID/start校验 | 中文账号和无效参数由打包 CLI 子进程验证。cabd0a0 的 Mac 延迟发送由应用内另开的真实 Unix 客户端 socket 验证 |
| 配置损坏保留、写失败内存回滚 | 现有保护 | 后继WIP已补回滚及坏UI拒绝 | 后继WIP已补回滚/JSON保留 | 双端独立 Core 对损坏及保存失败的单测通过，完整界面错误流程待验 |
| 自动更新：检查/来源/自动偏好 | Mac 现版使用签名 GitHub/官网通道，Win 为 Electron 候选 | 合成来源、签名说明校验、手动确认下载 | 合成来源、签名说明校验、手动确认下载 | 1aa0920 覆盖未发布保护和更新下载接线，应用内重启前保存和安装交接待实现 |
| 签名/下载大小hash/归档/身份验证 | 现版签名更新机制 | 签名、流式摘要校验、归档识别、AppKit 包身份与 arm64 | 签名、归档识别、PE32+ x64 与应用身份 | f26ca38 双端合成源实际下载、摘要拒错、归档验证和安装助手使用同一下载物通过 |
| 更新：退出/外部helper/替换/重开/失败回退 | Mac 现版已验合成升级 | 独立 QA helper 等旧进程退出，换包和失败恢复；普通 App 启动就绪待接线 | 独立 x64 QA helper 等旧进程退出并换包；普通 App 启动就绪待接线 | f26ca38 独立助手升级和失败回退通过。新增错误就绪收据下停止候选进程再回退的回归，等待后继双端运行 |
| 旧版登录资料保护 | 用户指定独立对照、本人首次重登 | 新ID/根/UUID，禁止导入旧Cookie/Keychain | 新ID/根/Profile | 当前未读写旧账号资料；用户真实验收仍未做 |

## 当前运行证据

- [原生运行 47288054601](https://github.com/Ian6733227/coze-account-browser/actions/runs/47288054601) 对应 `988a5fb1c9813e9a1ea5d858200cd8555d8c4884`。双端各 18 项 Core 单测通过。Mac 的两个打包进程通过 23、30 项；Windows Server CI 的三个打包进程通过 11、11、6 项。覆盖隔离、同源 Cookie 和本地存储重启保留、CLI、五平台昵称读取、同源弹窗、暂停和精确清除。
- 同一运行内，两端分别启动了独立的合成更新助手，升级到 0.1.1 和失败回退到 0.1.0 均保留合成资料。范围为无真实账号的独立测试包及文件哨兵，正式 feed、签发和用户窗口内升级仍待验。
- [后继运行 47288484005](https://github.com/Ian6733227/coze-account-browser/actions/runs/47288484005) 对应 `ebbaeba135f6c845dda3958635a722a510736b84`。Windows 套件和新增自动同步、WebView2 进程归属、批量刷新运行检查通过。Mac 首次打包进程在同源隔离后控制请求报 I/O 错误，未到第二阶段。修复为阻塞等待接收帧、处理部分写，并补专门的延迟连接回归。被替代的失败在原任务记录保留。
- [后继双绿 47288947257](https://github.com/Ian6733227/coze-account-browser/actions/runs/47288947257) 对应 `cabd0a0863d7789a131de1876589c531b5b2ee7c`。Mac 两进程 24、33 项，Win 三进程 11、11、8 项。两端实际批量重载、附件字节和自动昵称通过，Mac 延迟 IPC 帧通过。
- [窗口与账号操作 47292526112](https://github.com/Ian6733227/coze-account-browser/actions/runs/47292526112) 双绿。两端确认背景短时工作、主题、窗口恢复、离线帮助、排序、隐藏和目标删除。签名下载的合成包用于助手升级。
- [头像与侧栏 47293018220](https://github.com/Ian6733227/coze-account-browser/actions/runs/47293018220) 双绿。Mac 两个进程通过 25、42 项；Windows 三进程通过 12、12、15 项。
- [定时刷新与更新包 47293967903](https://github.com/Ian6733227/coze-account-browser/actions/runs/47293967903) 对应 f26ca383854f68115e6148f03e2b4d5644d7c52d。Mac 22 个核心单测，打包两阶段 25、43 项。Win 21 个核心单测，打包三阶段 12、12、16 项。定时刷新触发实际浏览页面重载，更新验证覆盖合成下载、独立助手、更新与回退。
- 真实平台登录、Win10/11 设备及整进程性能没有用 CI 代替验收。

## 性能前门

先关闭上表所有产品差项并形成逐项原生运行证据，再由T39核必要独验。基准脚本的纯协调测试不等于App功能测试；本次不先运行性能比较。届时两端分别同机同OS、同字节页面、相同真实加载账号数/视口/缓存/后台语义，比较启动、切换、CPU/整进程内存、稳定性和兼容代价；WebKit归属不明必须单列，不用主PID报胜。
