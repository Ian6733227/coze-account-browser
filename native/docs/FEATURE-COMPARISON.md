# 原生对照版逐项功能验收表

任务 COZE-NATIVE-COMPARE-20261204 / T19 / Issue10。基线：Mac现版2.4.15（main f356ee93），Windows Electron候选420e4c8/PR9；Windows候选的Server CI证据不能当Win10/11真人验收。原生运行证据固定在 c2c2a4a。后继修改和本轮测试记录在任务 CHECKPOINT。Mac原生最低macOS14，现版Electron支持macOS13，这是兼容代价，不降低系统最低版本数字冒称兼容。原生两端均独立资料目录，首次真实登录本人完成。现版与账号资料不覆盖。

此表区分“源码有入口”和“运行通过”。**没有原生运行证据的格子一律待验，不能继承Electron测试PASS。** 所有差项关闭后才允许启动性能比较；运行失败先修复，不能靠减少账号、隐藏后台工作、跳过更新器等办法进入性能阶段。

证据索引：Electron `embedded/src/main.cjs`、`browser.cjs`、`store.cjs`、`control*.cjs`、`identity.cjs`、`updater*.cjs` 与 `embedded/ui/app.js`；Mac原生 `native/macos/Sources/{NativeCompareCore,ZhijinhuaNativeCompareApp}`；Windows原生 `native/windows/src/{ZhijinhuaNativeCompare.Core,ZhijinhuaNativeCompare.App}`。详细测试输入与结果放原任务记录，模型报告只算作者自述。

| 功能/用户入口与数据 | Mac现版 / Win Electron候选 | Mac原生源码与差项 | Win原生源码与差项 | 原生验收证据/结论 |
|---|---|---|---|---|
| 平台选择：全部/扣子/豆包/WorkBuddy/Aily/Qwenwork | 原有平台菜单、独立账号 | 原生PopUp/添加对话框已有 | 原生ComboBox/编辑器已有 | 待逐项运行；五平台真登录本人验 |
| 同平台5个以上独立账号、Cookie与存储 | session partition隔离 | WKWebsiteDataStore独立UUID | WebView2独立ProfileName | 待合成同源相同key冲突/冷重启证据 |
| 单窗口切换，其他账号真实后台运行 | WebContentsView/backgroundThrottling:false | 全部非隐藏非暂停账号启动导航；WebKit后台节流无法承诺等同 | 全部启动导航；WebView2状态待验 | 必须检查每账号page ready/事件/tick/visibility，未达不测性能 |
| 点击关闭/未打开账号重新打开 | 原行点击打开 | select+ensurePrimaryLoaded | SelectAccountAsync+EnsurePrimary | 待首次/暂停/清除/关闭最后页四路径 |
| 启动自动打开与恢复选中 | 原有 | 启动bootstrap、保存UI/页签；原生会话持久化待证 | 启动bootstrap/UiState；待证 | 非加载空壳数PASS |
| 稳定编号与头像默认图标 | 每行含编号/平台默认图 | 原生图片+编号，已从重排解耦 | 原生ImageList/平台图片 | 待筛选/排序/新增删除后的界面证据 |
| 自定义名称、备注、网页昵称开关 | 编辑器 | NSAlert编辑器与Store | AccountEditorDialog | 待保存/取消/失败回滚、中文路径 |
| 自动昵称与头像 | 现有固定profile reader、头像策略 | fixed reader+callAsyncJavaScript+独立头像下载 | fixed reader+WebMessage结果桥+独立头像下载 | 待5平台合成DOM/API夹具，真实页面兼容本人验 |
| 自定义头像/裁剪/恢复默认 | 现有 | 原生选图、方形PNG；默认/同步模式界面需继续对照 | 原生选图方形PNG/模式 | 待大图/损坏图/取消/默认图/同步优先级 |
| 全部平台/单平台排序、隐藏/显示隐藏 | 原有菜单 | 原生右键上移/下移/隐藏+More显示 | 原生菜单+排序/隐藏 | 待筛选边界、不串号与重启保存 |
| 右键/双击/长按/键盘操作 | 原有pointer/context事件 | AccountTableView右键/双击/长按/Control-Space | 右键/双击/长按及键盘入口已有 | 两端均已补入口，真实原生输入仍待验证 |
| 暂停页面释放资源、重开保留登录 | 原有 | 释放WebView、保留UUID；暂停页签恢复仍需对照 | 释放WebView、保留Profile；暂停恢复需验 | 待原生运行与冷重启 |
| 仅清除登录资料：具名确认/取消 | 原有 | WK精确UUID异步清除，不阻塞主线程 | 精确Profile.ClearBrowsingDataAsync异步 | 待清除确实完成/其他账号不变/失败保留 |
| 删除账号并清除登录资料 | 本人指定“移除且清除” | 清除成功后移除；下一选中/最后账号 | 异步清除后移除 | 待未打开账号也能删、取消/清除失败/最后账号 |
| 附加页签打开、选中、关闭、恢复 | 原有 | WK额外WebView/Segment与Cmd-W | WebView2 Tabs/上下文关闭 | 待主副页与重启状态 |
| 登录/授权弹窗保持opener和同账号 | 现有专门处理 | 使用WK传入configuration，待真实夹具 | 当前NewWindow deferral仍缺正确e.NewWindow绑定 | Windows源码差项，不能冒OAuth通过 |
| 上传文件/下载保存/取消 | 原有 | WKOpenPanel/Download委托；需完整响应下载和夹具 | 默认上传/原生保存；自检上传未接 | 待本地fixture原生打开/保存/取消，不测真实上传 |
| 当前页刷新、后退/前进、首页、缩放 | 原有快捷键与菜单 | 原生应用菜单与WK快捷操作 | 当前快捷键矩阵不完整 | Windows缩放/首页等差项；真实焦点要原生验 |
| 一键刷新全部已运行账号及副页 | 原有刷新按钮+合并策略 | 左栏小刷新、异步合并 | 左栏刷新、遍历Tabs | 待非打开/暂停/加载/模态跳过及失败明细 |
| 定时刷新关/15/30/60/1440分钟 | 原有右键刷新菜单 | More子菜单/持久化/重设Timer | 原生选择器/持久化 | 待受控时钟；不会承诺代领积分 |
| 11个主题、网页明暗偏好 | 原有 | More主题/NSAppearance | native主题/PreferredColorScheme | 待主题实际生效、持久化/文字可读性 |
| 收起侧栏、底部紧凑且无整页状态栏 | 现版49/81px | 左栏76px紧凑版；与现版尺寸待评估 | 49px布局仍有控制溢出/标题布局差项 | 需实际界面核查，不以编译代替 |
| X最小化，正常退出保存 | 现版无每次退出确认 | windowShouldClose miniaturize；退出写receipt | 用户关闭隐藏到托盘；退出保存失败要拦截 | 待真实窗口X/恢复与退出；会话flush也需证 |
| 模态编辑/帮助/确认保护，CLI忙拒绝 | 原有overlay/UI_BUSY | 模态shield与主线程串行IPC | UI overlay与异步TCS IPC | 待界面及CLI交叉输入测试 |
| 离线帮助/教程视频，低打扰品牌入口 | 原包帮助、视频、工具链接 | 打包资源/help窗口；部分工具入口待齐 | 帮助/视频资源已加入，视频入口仍缺 | 差项未关闭；需离开源码目录后验包 |
| CLI启动/附着/账号/状态/切换/打开/侧栏 | 原有直接本地IPC | Unix socket、身份/权限/字段校验 | CurrentUserOnly pipe+root/SID/start校验 | 待真实可执行CLI、中文/模态/归档/未知字段/旧版端点 |
| 配置损坏保留、写失败内存回滚 | 现有保护 | 后继WIP已补回滚及坏UI拒绝 | 后继WIP已补回滚/JSON保留 | 新失败保护单测待CI，不是已PASS |
| 自动更新：检查/来源/自动偏好 | 现版签名GitHub/官网通道 | native通道未发布；GUI完整偏好/服务接线仍缺 | native通道未发布；GUI完整偏好/服务接线仍缺 | 源码差项，原生不得指向Electron正式包 |
| 签名/下载大小hash/归档/身份验证 | 现版机制+已验历史 | R5候选+Codex严格归档/有界流下载，未完整运行 | R6候选仍需完整归档/PE/依赖闭包审核 | 纯单测不足覆盖真实下载/包 |
| 更新：退出/外部helper/替换/重开/失败回退 | 现版已验合成升级 | 存在候选代码，但ready由helper写/重开回退不完整 | R6有helper候选，QA脚本还非完整新App验收 | 必须真实outside-helper链；未验不测性能 |
| 旧版登录资料保护 | 用户指定独立对照、本人首次重登 | 新ID/根/UUID，禁止导入旧Cookie/Keychain | 新ID/根/Profile | 当前未读写旧账号资料；用户真实验收仍未做 |

## 当前运行证据

- GitHub [run 47286184299](https://github.com/Ian6733227/coze-account-browser/actions/runs/47286184299) 对应 `c2c2a4ae6fb9cae21708e2f0f00fa964851e7d20`。Mac 和 Windows 的 18 项核心单测各自通过。
- Mac 跑了两个独立进程，打包运行报告为 18 项和 22 项通过。5 个真实加载的本地测试页面逐个验证同源存储隔离及重启读回，也调用打包后的 CLI 按中文名切换账号。
- Windows Server CI 跑了三个独立进程，打包运行报告为 10、10、3 项通过。7 个合成账号参与测试，验过前一进程写入的持久 Cookie 和本地存储，打包 CLI 按中文名切换与拒绝无效参数也通过。
- 后继 `66fb69e` 开始实际运行独立更新助手，合成包尝试从 0.1.0 替换到 0.1.1，并验证程序无法就绪时恢复旧包。该测试只覆盖隔离实物，正式签名及真实登录窗口内的更新流程依然需要独立验收。
- 真实平台、真实设备兼容性、当前所有功能的原生运行证据与同条件性能数据仍待补齐。

## 性能前门

先关闭上表所有产品差项并形成逐项原生运行证据，再由T39核必要独验。基准脚本的纯协调测试不等于App功能测试；本次不先运行性能比较。届时两端分别同机同OS、同字节页面、相同真实加载账号数/视口/缓存/后台语义，比较启动、切换、CPU/整进程内存、稳定性和兼容代价；WebKit归属不明必须单列，不用主PID报胜。
