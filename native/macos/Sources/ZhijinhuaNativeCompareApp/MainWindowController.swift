import AppKit
import WebKit
import UniformTypeIdentifiers
import NativeCompareCore

final class MainWindowController: NSWindowController, NSWindowDelegate {
    private static let sidebarCompactWidth: CGFloat = 76
    private static let sidebarExpandedWidth: CGFloat = 260
    private let runtime: AppRuntime
    private let sidebar = AccountTableView(frame: .zero)
    private let scroll = NSScrollView()
    private let webHost = NSView()
    private let tabStrip = NSSegmentedControl()
    private let footer = NSStackView()
    private let sidebarToolbar = NSStackView()
    private let platformChooser = NSPopUpButton()
    private var shield: ModalShieldView?
    private var sidebarWidthConstraint: NSLayoutConstraint!
    private var helpController: HelpWindowController?
    private var renderingSelection = false
    private var updateCheckInFlight = false
    private var restartOffer: (version: String, confirm: () -> Void)?
    private var restartProbe: (approve: Bool, completion: (Bool) -> Void)?

    init(runtime: AppRuntime) {
        self.runtime = runtime
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        runtime.windowController = self
        window.title = runtime.config.identity.displayName
        window.delegate = self
        window.minSize = NSSize(width: 960, height: 640)
        window.center()
        buildChrome()
        applyTheme()
        reloadChrome()
        layoutWebArea()
        installApplicationMenu()
        scheduleAutomaticUpdateCheck()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func buildChrome() {
        guard let content = window?.contentView else { return }
        let root = NSStackView()
        root.orientation = .vertical
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        let body = NSStackView()
        body.orientation = .horizontal
        body.alignment = .top
        body.spacing = 0
        let left = NSStackView()
        left.orientation = .vertical
        left.spacing = 8
        left.alignment = .leading
        left.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.documentView = sidebar
        sidebar.headerView = nil
        sidebar.rowHeight = 64
        sidebar.allowsEmptySelection = true
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("account"))
        column.resizingMask = .autoresizingMask
        sidebar.addTableColumn(column)
        sidebar.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        sidebar.delegate = self
        sidebar.dataSource = self
        sidebar.doubleAction = #selector(doubleClickAccount)
        sidebar.target = self
        sidebar.contextMenu = { [weak self] event in
            guard let self else { return nil }
            return self.tableView(self.sidebar, menuFor: event)
        }
        sidebarWidthConstraint = left.widthAnchor.constraint(equalToConstant: sidebarWidth)
        let right = NSStackView()
        right.orientation = .vertical
        right.spacing = 0
        tabStrip.segmentCount = 0
        tabStrip.target = self
        tabStrip.action = #selector(tabChanged)
        webHost.translatesAutoresizingMaskIntoConstraints = false
        webHost.wantsLayer = true
        right.addArrangedSubview(tabStrip)
        right.addArrangedSubview(webHost)
        footer.orientation = .horizontal
        footer.spacing = 4
        let refresh = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "全部刷新")!, target: self, action: #selector(refreshAll))
        refresh.toolTip = "刷新所有正在运行的账号网页"
        let more = NSButton(image: NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "更多")!, target: self, action: #selector(moreMenu(_:)))
        footer.addArrangedSubview(refresh)
        footer.addArrangedSubview(more)
        buildSidebarToolbar()
        left.addArrangedSubview(sidebarToolbar)
        left.addArrangedSubview(scroll)
        left.addArrangedSubview(footer)
        body.addArrangedSubview(left)
        body.addArrangedSubview(right)
        root.addArrangedSubview(body)
        NSLayoutConstraint.activate([
            sidebarWidthConstraint,
            body.widthAnchor.constraint(equalTo: root.widthAnchor),
            body.heightAnchor.constraint(equalTo: root.heightAnchor),
            left.heightAnchor.constraint(equalTo: body.heightAnchor),
            right.heightAnchor.constraint(equalTo: body.heightAnchor),
            scroll.widthAnchor.constraint(equalTo: left.widthAnchor),
            sidebarToolbar.widthAnchor.constraint(lessThanOrEqualTo: left.widthAnchor),
            footer.widthAnchor.constraint(lessThanOrEqualTo: left.widthAnchor),
            webHost.widthAnchor.constraint(equalTo: right.widthAnchor),
            webHost.heightAnchor.constraint(greaterThanOrEqualToConstant: 400)
        ])
        runtime.attachAllWebViews(to: webHost)
    }

    private func buildSidebarToolbar() {
        let bar = sidebarToolbar
        bar.orientation = .vertical
        bar.alignment = .leading
        bar.spacing = 4
        let platform = platformChooser
        platform.addItem(withTitle: "全部平台")
        platform.item(at: 0)?.representedObject = "all"
        for (id, def) in runtime.config.platforms.sorted(by: { $0.key < $1.key }) {
            platform.addItem(withTitle: def.label)
            platform.lastItem?.representedObject = id
        }
        if let selected = platform.itemArray.first(where: { $0.representedObject as? String == runtime.store.ui.platformView }) {
            platform.select(selected)
        }
        platform.target = self; platform.action = #selector(platformChanged(_:))
        platform.toolTip = "切换平台"
        platform.cell?.lineBreakMode = .byTruncatingTail
        platform.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let add = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "添加账号")!, target: self, action: #selector(addAccount))
        let collapse = NSButton(image: NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "收起或展开账号栏")!, target: self, action: #selector(toggleSidebar))
        bar.addArrangedSubview(platform)
        let buttons = NSStackView(views: [add, collapse]); buttons.spacing = 4
        bar.addArrangedSubview(buttons)
    }
    @objc private func toggleSidebar() { runtime.setSidebarCollapsed(!runtime.sidebarCollapsed) }

    func reloadChrome() {
        renderingSelection = true
        defer { renderingSelection = false }
        if let item = platformChooser.itemArray.first(where: { $0.representedObject as? String == runtime.store.ui.platformView }) {
            platformChooser.select(item)
        }
        sidebar.reloadData()
        if let selected = runtime.selectedAccountId, let index = visibleAccounts.firstIndex(where: { $0.id == selected }) {
            sidebar.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else { sidebar.deselectAll(nil) }
        reloadTabs()
    }
    func layoutWebArea() {
        runtime.attachAllWebViews(to: webHost)
        if let id = runtime.selectedAccountId {
            runtime.session(for: try! runtime.store.get(id)).attach(to: webHost)
        }
        reloadTabs()
    }

    func applySidebarLayout() {
        sidebarWidthConstraint.constant = sidebarWidth
        reloadChrome()
    }

    private var sidebarWidth: CGFloat {
        runtime.sidebarCollapsed ? Self.sidebarCompactWidth : Self.sidebarExpandedWidth
    }

    func verifySidebarWindowWidths() -> Bool {
        guard runtime.synthetic, let window, let content = window.contentView,
              let left = sidebarToolbar.superview else { return false }
        let savedFrame = window.frame
        let savedMode = runtime.sidebarCollapsed
        defer {
            window.setFrame(savedFrame, display: true)
            runtime.setSidebarCollapsed(savedMode)
        }
        for width: CGFloat in [960, 1100, 1440] {
            var frame = savedFrame
            frame.size.width = width
            window.setFrame(frame, display: true)
            for collapsed in [true, false] {
                runtime.setSidebarCollapsed(collapsed)
                content.layoutSubtreeIfNeeded()
                let controls = sidebarToolbar.arrangedSubviews + footer.arrangedSubviews
                guard abs(left.bounds.width - sidebarWidth) < 1,
                      webHost.bounds.width >= 640,
                      controls.allSatisfy({ left.bounds.insetBy(dx: -1, dy: -1).contains($0.convert($0.bounds, to: left)) }) else {
                    return false
                }
            }
        }
        return true
    }

    func verifyPlatformSelection() throws -> Bool {
        guard runtime.synthetic else { return false }
        let accounts = runtime.store.orderedAccounts().filter { !$0.archived }
        let previousView = runtime.store.ui.platformView
        let previousSelection = runtime.selectedAccountId
        let views = Dictionary(uniqueKeysWithValues: accounts.compactMap { account in
            runtime.sessionById(account.id)?.currentWebView().map { (account.id, ObjectIdentifier($0)) }
        })
        guard views.count == accounts.count else { return false }
        defer {
            try? runtime.setPlatformView(previousView)
            if let previousSelection { runtime.select(accountId: previousSelection) }
        }
        for item in platformChooser.itemArray {
            guard let platform = item.representedObject as? String else { return false }
            platformChooser.select(item)
            platformChanged(platformChooser)
            let expected = accounts.filter { runtime.config.matchesPlatform(account: $0, view: platform) }
            guard runtime.store.ui.platformView == platform, visibleAccounts.map(\.id) == expected.map(\.id),
                  let active = runtime.selectedAccountId, expected.contains(where: { $0.id == active }),
                  sidebar.selectedRow >= 0, visibleAccounts[sidebar.selectedRow].id == active else {
                return false
            }
        }
        return accounts.allSatisfy { account in
            runtime.sessionById(account.id)?.currentWebView().map(ObjectIdentifier.init) == views[account.id]
        }
    }

    func applyTheme() {
        let themeId = runtime.store.ui.theme
        let theme = runtime.config.themes[themeId] ?? runtime.config.themes["classic"]!
        window?.appearance = theme.scheme == "dark" ? NSAppearance(named: .darkAqua) : NSAppearance(named: .aqua)
        window?.contentView?.wantsLayer = true
        scroll.wantsLayer = true
        scroll.backgroundColor = NSColor.fromHex(theme.colors["sidebar"] ?? "#f7f7f5")
        sidebar.backgroundColor = scroll.backgroundColor
        window?.contentView?.layer?.backgroundColor = NSColor.fromHex(theme.colors["surface"] ?? "#fff").cgColor
        scroll.layer?.backgroundColor = NSColor.fromHex(theme.colors["sidebar"] ?? "#f7f7f5").cgColor
        runtime.forEachSession { session in
            session.applyPreferredAppearance(theme.scheme == "dark")
            session.currentWebView()?.underPageBackgroundColor = NSColor.fromHex(theme.colors["surface"] ?? "#fff")
        }
    }

    private func reloadTabs() {
        tabStrip.segmentCount = 0
        tabStrip.isHidden = true
        guard let id = runtime.selectedAccountId, let session = runtime.sessionById(id) else { return }
        let snaps = session.tabSnapshots(platform: (try? runtime.store.get(id).platform) ?? "coze")
        tabStrip.isHidden = snaps.count <= 1
        for (idx, _) in snaps.enumerated() {
            tabStrip.segmentCount = snaps.count
            tabStrip.setLabel("页\(idx+1)", forSegment: idx)
            tabStrip.setSelected(idx == snaps.firstIndex(where: { ($0["active"] as? Bool) == true }), forSegment: idx)
        }
    }

    func setBusy(_ busy: Bool) {
        runtime.isBusy = busy
        if busy {
            let s = ModalShieldView(frame: webHost.bounds)
            s.autoresizingMask = [.width, .height]
            webHost.addSubview(s)
            shield = s
        } else {
            shield?.removeFromSuperview()
            shield = nil
        }
    }

    func showError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.runModal()
    }

    func restoreAndFocus() {
        window?.makeKeyAndOrderFront(nil)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
    }

    @objc private func refreshAll() { runtime.refreshAllOpenPages() }
    @objc private func platformChanged(_ sender: NSPopUpButton) {
        let view = sender.selectedItem?.representedObject as? String ?? "all"
        do { try runtime.setPlatformView(view) }
        catch { reloadChrome(); showError(error) }
    }

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        guard let theme = sender.selectedItem?.representedObject as? String else { return }
        do { try runtime.store.setTheme(theme) } catch { showError(error) }
        applyTheme()
    }

    @objc private func refreshTimerChanged(_ sender: NSPopUpButton) {
        guard let minutes = sender.selectedItem?.representedObject as? Int else { return }
        do { try runtime.store.setRefreshMinutes(minutes); runtime.scheduleRefreshTimer() } catch { showError(error) }
    }

    @objc private func toggleHidden(_ sender: NSButton) {
        do { try runtime.store.setShowArchived(sender.state == .on) } catch { showError(error) }
        reloadChrome()
    }

    @objc private func addAccount() {
        setBusy(true)
        defer { setBusy(false) }
        let alert = NSAlert()
        alert.messageText = "添加账号"
        let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: 320, height: 90))
        stack.orientation = .vertical
        let name = NSTextField(string: "新账号")
        let platform = NSPopUpButton()
        for (id, def) in runtime.config.platforms.sorted(by: { $0.key < $1.key }) {
            platform.addItem(withTitle: def.label)
            platform.lastItem?.representedObject = id
        }
        stack.addArrangedSubview(name)
        stack.addArrangedSubview(platform)
        alert.accessoryView = stack
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let pid = platform.selectedItem?.representedObject as? String ?? "coze"
        do {
            _ = try runtime.store.add(name: name.stringValue, note: "", useProfileName: true, platform: pid)
            let account = runtime.store.accounts.last!
            let home = runtime.navigationHome(platform: pid, accountId: account.id).absoluteString
            runtime.session(for: account).ensurePrimaryLoaded(url: home, platform: pid)
            runtime.select(accountId: account.id)
            reloadChrome()
            layoutWebArea()
        } catch { showError(error) }
    }

    @objc private func moreMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: "帮助", action: #selector(openHelp), keyEquivalent: "")
        menu.addItem(withTitle: "教程视频", action: #selector(openTutorial), keyEquivalent: "")
        menu.addItem(withTitle: "工具目录（可选）", action: #selector(openCatalog), keyEquivalent: "")
        menu.addItem(.separator())
        let unified = menu.addItem(withTitle: "统一登录（敬请期待）", action: nil, keyEquivalent: "")
        unified.isEnabled = false
        let updateItem = menu.addItem(withTitle: "软件更新…", action: nil, keyEquivalent: "")
        updateItem.submenu = buildUpdateMenu()
        let themes = NSMenu(title: "主题")
        for (id, theme) in runtime.config.themes.sorted(by: { $0.key < $1.key }) {
            let item = themes.addItem(withTitle: theme.label, action: #selector(themeMenuChanged(_:)), keyEquivalent: "")
            item.representedObject = id; item.target = self; item.state = runtime.store.ui.theme == id ? .on : .off
        }
        let themeItem = menu.addItem(withTitle: "主题", action: nil, keyEquivalent: ""); themeItem.submenu = themes
        let timers = NSMenu(title: "定时刷新")
        for (minutes, label) in [(0, "关闭"), (15, "每15分钟"), (30, "每30分钟"), (60, "每小时"), (1440, "每天")] {
            let item = timers.addItem(withTitle: label, action: #selector(timerMenuChanged(_:)), keyEquivalent: "")
            item.representedObject = minutes; item.target = self; item.state = runtime.store.ui.refreshMinutes == minutes ? .on : .off
        }
        let timerItem = menu.addItem(withTitle: "定时刷新", action: nil, keyEquivalent: ""); timerItem.submenu = timers
        menu.addItem(withTitle: runtime.store.ui.showArchived ? "不显示隐藏账号" : "显示隐藏账号", action: #selector(hiddenMenuChanged), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc private func themeMenuChanged(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        do { try chooseTheme(id) } catch { showError(error) }
    }

    func chooseTheme(_ id: String) throws {
        try runtime.store.setTheme(id)
        applyTheme()
    }
    @objc private func timerMenuChanged(_ sender: NSMenuItem) {
        guard let minutes = sender.representedObject as? Int else { return }
        do { try runtime.store.setRefreshMinutes(minutes); runtime.scheduleRefreshTimer() } catch { showError(error) }
    }
    @objc private func hiddenMenuChanged() {
        do { try runtime.store.setShowArchived(!runtime.store.ui.showArchived); reloadChrome() } catch { showError(error) }
    }
    @objc private func openHelp() {
        helpController = HelpWindowController()
        setBusy(true)
        defer { setBusy(false) }
        helpController?.showWindow(nil)
        if let help = helpController?.window { NSApp.runModal(for: help) }
    }

    @objc private func openTutorial() { HelpWindowController().showTutorial() }

    @objc private func openCatalog() {
        if let url = URL(string: "https://www.zhijinhua.cn/") { NSWorkspace.shared.open(url) }
    }

    private func buildUpdateMenu() -> NSMenu {
        let prefs = NativeUpdateClient.loadPreferences(paths: runtime.paths)
        let menu = NSMenu()
        menu.addItem(withTitle: "当前版本 \(runtime.config.identity.version)", action: nil, keyEquivalent: "").isEnabled = false
        let check = menu.addItem(
            withTitle: updateCheckInFlight ? "正在检查更新…" : "检查更新",
            action: #selector(runManualUpdateCheck),
            keyEquivalent: ""
        )
        check.target = self
        check.isEnabled = !updateCheckInFlight && !runtime.isBusy
        if restartOffer != nil {
            let restart = menu.addItem(withTitle: "安装并重新启动…", action: #selector(confirmUpdateRestart), keyEquivalent: "")
            restart.target = self
        }
        menu.addItem(.separator())
        let automatic = menu.addItem(withTitle: "启动时自动检查更新", action: #selector(toggleAutomaticUpdate(_:)), keyEquivalent: "")
        automatic.target = self
        automatic.state = prefs.automatic ? .on : .off
        let sources = NSMenu(title: "更新来源")
        for (id, label) in [("auto", "自动选择（官网优先）"), ("server", "官网"), ("github", "GitHub")] {
            let item = sources.addItem(withTitle: label, action: #selector(updateSourceChanged(_:)), keyEquivalent: "")
            item.representedObject = id
            item.target = self
            item.state = prefs.source.rawValue == id ? .on : .off
        }
        let sourceItem = menu.addItem(withTitle: "更新来源", action: nil, keyEquivalent: "")
        sourceItem.submenu = sources
        return menu
    }

    func offerUpdateRestart(version: String, confirm: @escaping () -> Void) {
        restartOffer = (version, confirm)
    }

    @objc private func confirmUpdateRestart() {
        guard let offer = restartOffer, let window, !runtime.isBusy else { return }
        let alert = NSAlert()
        alert.messageText = "安装版本 \(offer.version)并重新启动？"
        alert.informativeText = "工作台会先保存会话，再退出并安装已校验的更新。"
        let install = alert.addButton(withTitle: "安装并重新启动")
        let cancel = alert.addButton(withTitle: "稍后")
        install.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        setBusy(true)
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.setBusy(false)
            let approved = response == .alertFirstButtonReturn
            self.restartProbe?.completion(approved)
            self.restartProbe = nil
            if approved { offer.confirm() }
        }
        if let probe = restartProbe {
            DispatchQueue.main.async { (probe.approve ? install : cancel).performClick(nil) }
        }
    }

    func exerciseUpdateRestart(approve: Bool) async -> Bool {
        guard runtime.synthetic, let item = buildUpdateMenu().items.first(where: { $0.action == #selector(confirmUpdateRestart) }) else { return false }
        return await withCheckedContinuation { continuation in
            restartProbe = (approve, { continuation.resume(returning: $0) })
            if !NSApp.sendAction(#selector(confirmUpdateRestart), to: self, from: item) {
                restartProbe = nil
                continuation.resume(returning: false)
            }
        }
    }

    @objc private func runManualUpdateCheck() {
        Task { @MainActor in
            await performUpdateCheck(userInitiated: true)
        }
    }

    @objc private func toggleAutomaticUpdate(_ sender: NSMenuItem) {
        var prefs = NativeUpdateClient.loadPreferences(paths: runtime.paths)
        let next = sender.state == .off
        sender.state = next ? .on : .off
        prefs.automatic = next
        do { try NativeUpdateClient.savePreferences(prefs, paths: runtime.paths) }
        catch {
            sender.state = next ? .off : .on
            showError(error)
        }
    }

    @objc private func updateSourceChanged(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let source = UpdateCheckSource(rawValue: raw) else { return }
        var prefs = NativeUpdateClient.loadPreferences(paths: runtime.paths)
        prefs.source = source
        do { try NativeUpdateClient.savePreferences(prefs, paths: runtime.paths) }
        catch { showError(error) }
    }

    private func scheduleAutomaticUpdateCheck() {
        guard !runtime.synthetic else { return }
        let prefs = NativeUpdateClient.loadPreferences(paths: runtime.paths)
        guard prefs.automatic else { return }
        Task { @MainActor in
            await performUpdateCheck(userInitiated: false)
        }
    }

    @MainActor
    private func performUpdateCheck(userInitiated: Bool) async {
        guard !updateCheckInFlight, !runtime.isBusy else { return }
        updateCheckInFlight = true
        defer { updateCheckInFlight = false }
        let prefs = NativeUpdateClient.loadPreferences(paths: runtime.paths)
        let outcome = await NativeUpdateClient.check(identity: runtime.config.identity, preferences: prefs)
        guard !runtime.isBusy else { return }
        switch outcome.phase {
        case .channelUnpublished:
            if userInitiated {
                presentInfo(
                    message: "原生对照版更新尚未发布。",
                    detail: "发布方启用原生通道前，客户端不会访问更新服务器。"
                )
            }
        case .current:
            if userInitiated {
                presentInfo(message: "已是最新版本", detail: "当前版本 \(runtime.config.identity.version)。")
            }
        case .available(let version, let source):
            let channel = source == .github ? "GitHub" : (source == .server ? "官网" : "自动")
            guard userInitiated, let envelope = outcome.envelope else {
                presentInfo(message: "发现版本 \(version)", detail: "打开软件更新可以下载安装包。")
                return
            }
            let alert = NSAlert()
            alert.messageText = "发现版本 \(version)"
            alert.informativeText = "从\(channel)下载安装包。下载完成后可手动安装。"
            alert.addButton(withTitle: "下载更新包")
            alert.addButton(withTitle: "稍后")
            setBusy(true)
            let response = alert.runModal()
            setBusy(false)
            if response == .alertFirstButtonReturn {
                do {
                    let archive = try await NativeUpdateService.downloadForManualInstall(
                        envelope: envelope, source: source, paths: runtime.paths, identity: runtime.config.identity)
                    NSWorkspace.shared.activateFileViewerSelecting([archive])
                } catch { presentInfo(message: "下载安装包未完成", detail: error.localizedDescription) }
            }
        case .error(let message):
            if userInitiated { presentInfo(message: "暂时无法检查更新", detail: message) }
        }
    }

    private func presentInfo(message: String, detail: String) {
        guard let window, !runtime.isBusy else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.alertStyle = .informational
        alert.addButton(withTitle: "好")
        setBusy(true)
        alert.beginSheetModal(for: window) { [weak self] _ in self?.setBusy(false) }
    }

    @objc private func tabChanged() {
        guard let id = runtime.selectedAccountId, let session = runtime.sessionById(id) else { return }
        session.selectTab(at: tabStrip.selectedSegment)
    }
    @objc func closeActivePage() {
        guard let id = runtime.selectedAccountId, let session = runtime.sessionById(id), let tab = session.activeTabId else { return }
        runtime.closePage(accountId: id, tabId: tab)
    }
    @objc func reloadPage() { activeSession?.reload() }
    @objc func backPage() { activeSession?.goBack() }
    @objc func forwardPage() { activeSession?.goForward() }
    @objc func homePage() {
        guard let id = runtime.selectedAccountId, let account = try? runtime.store.get(id), let session = runtime.sessionById(id) else { return }
        session.navigateCurrent(to: runtime.navigationHome(platform: account.platform ?? "coze", accountId: id))
    }
    @objc func zoomIn() { activeSession?.applyZoom(min(2, (activeSession?.currentWebView()?.pageZoom ?? 1) + 0.1)) }
    @objc func zoomOut() { activeSession?.applyZoom(max(0.5, (activeSession?.currentWebView()?.pageZoom ?? 1) - 0.1)) }
    @objc func resetZoom() { activeSession?.applyZoom(1) }
    private var activeSession: AccountSession? { runtime.selectedAccountId.flatMap { runtime.sessionById($0) } }
    func installApplicationMenu() {
        let main = NSMenu()
        let app = NSMenu(); let appItem = NSMenuItem(); appItem.submenu = app; main.addItem(appItem)
        app.addItem(withTitle: "退出原生对照版", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let view = NSMenu(title: "页面"); let item = NSMenuItem(title: "页面", action: nil, keyEquivalent: ""); item.submenu = view; main.addItem(item)
        let entries: [(String, Selector, String)] = [
            ("刷新当前网页", #selector(reloadPage), "r"), ("关闭当前网页", #selector(closeActivePage), "w"),
            ("后退", #selector(backPage), "["), ("前进", #selector(forwardPage), "]"),
            ("平台首页", #selector(homePage), "h"), ("放大", #selector(zoomIn), "="),
            ("缩小", #selector(zoomOut), "-"), ("实际大小", #selector(resetZoom), "0")]
        for (label, action, key) in entries { let command = view.addItem(withTitle: label, action: action, keyEquivalent: key); command.target = self }
        let accounts = NSMenu(title: "账号")
        let accountsItem = NSMenuItem(title: "账号", action: nil, keyEquivalent: ""); accountsItem.submenu = accounts; main.addItem(accountsItem)
        for index in 1...9 {
            let item = accounts.addItem(withTitle: "切换账号 \(index)", action: #selector(switchNumberedAccount(_:)), keyEquivalent: String(index))
            item.tag = index; item.target = self
        }
        NSApp.mainMenu = main
    }

    @objc private func switchNumberedAccount(_ sender: NSMenuItem) {
        guard !runtime.isBusy, runtime.store.accounts.indices.contains(sender.tag - 1) else { return }
        let account = runtime.store.accounts[sender.tag - 1]
        if !account.archived { runtime.select(accountId: account.id) }
    }

    override func keyDown(with event: NSEvent) {
        guard let selected = runtime.selectedAccountId, let session = runtime.sessionById(selected) else {
            super.keyDown(with: event); return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "r": session.reload(); return
            case "[": session.goBack(); return
            case "]": session.goForward(); return
            case "=": session.applyZoom(min(2, (session.currentWebView()?.pageZoom ?? 1) + 0.1)); return
            case "-": session.applyZoom(max(0.5, (session.currentWebView()?.pageZoom ?? 1) - 0.1)); return
            default: break
            }
        }
        super.keyDown(with: event)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        window?.miniaturize(nil)
        return false
    }
}

extension MainWindowController: NSTableViewDataSource, NSTableViewDelegate {
    private var visibleAccounts: [AccountRecord] {
        runtime.store.orderedAccounts().filter { account in
            runtime.config.matchesPlatform(account: account, view: runtime.store.ui.platformView) &&
                (!account.archived || runtime.store.ui.showArchived || account.id == runtime.selectedAccountId)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visibleAccounts.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let account = visibleAccounts[row]
        let number = runtime.store.accountNumber(for: account.id) ?? 0
        let cell = NSTableCellView()
        var image = AppResourceLocator.platformIcon(platform: account.platform ?? "coze")
        if let data = AvatarCodec.decode(account.displayAvatar), let picked = NSImage(data: data) { image = picked }
        let icon = NSImageView(image: image ?? NSImage())
        icon.frame = NSRect(x: 8, y: 12, width: 36, height: 36)
        icon.imageScaling = .scaleProportionallyUpOrDown
        cell.addSubview(icon)
        let badge = NSTextField(labelWithString: String(number)); badge.font = .systemFont(ofSize: 10, weight: .semibold)
        badge.frame = NSRect(x: 34, y: 4, width: 26, height: 16); cell.addSubview(badge)
        if !runtime.sidebarCollapsed {
            let text = NSTextField(labelWithString: account.displayName)
            text.font = .systemFont(ofSize: 14, weight: .medium)
            text.lineBreakMode = .byTruncatingTail
            text.frame = NSRect(x: 56, y: 31, width: 190, height: 20)
            let state = runtime.sessionById(account.id)?.isRunning == true ? (account.id == runtime.selectedAccountId ? "当前网页" : "后台运行") : "网页未打开"
            let note = NSTextField(labelWithString: "\(runtime.config.platforms[account.platform ?? "coze"]?.label ?? "") · \(state)")
            note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
            note.frame = NSRect(x: 56, y: 12, width: 190, height: 18)
            cell.addSubview(text); cell.addSubview(note)
        }
        cell.toolTip = "#\(number) \(account.displayName) · \(account.note)"
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !renderingSelection else { return }
        let row = sidebar.selectedRow
        guard row >= 0, row < visibleAccounts.count else { return }
        runtime.select(accountId: visibleAccounts[row].id)
        layoutWebArea()
    }

    func tableView(_ tableView: NSTableView, menuFor event: NSEvent) -> NSMenu? {
        let point = tableView.convert(event.locationInWindow, from: nil)
        let row = tableView.row(at: point)
        guard row >= 0 else { return nil }
        let account = visibleAccounts[row]
        let menu = NSMenu()
        menu.addItem(withTitle: "编辑", action: #selector(editAccount(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: "同步资料", action: #selector(syncAccount(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: "暂停页面", action: #selector(pauseAccount(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: "上移", action: #selector(moveAccountUp(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: "下移", action: #selector(moveAccountDown(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: account.archived ? "取消隐藏" : "隐藏", action: #selector(toggleHide(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: "仅清除登录…", action: #selector(clearData(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: "删除账号…", action: #selector(deleteAccount(_:)), keyEquivalent: "").representedObject = account.id
        menu.items.forEach { $0.target = self }
        return menu
    }

    @objc private func doubleClickAccount() {
        guard let event = NSApp.currentEvent, let menu = tableView(sidebar, menuFor: event) else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: sidebar)
    }

    @objc private func editAccount(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        guard let account = try? runtime.store.get(id) else { return }
        setBusy(true)
        defer { setBusy(false) }
        let alert = NSAlert()
        alert.messageText = "编辑账号 #\(runtime.store.accountNumber(for: id) ?? 0)"
        let name = NSTextField(string: account.name)
        let note = NSTextField(string: account.note)
        let useProfile = NSButton(checkboxWithTitle: "使用网页昵称", target: nil, action: nil)
        useProfile.state = account.useProfileName ? .on : .off
        let modes = NSPopUpButton()
        let avatarModes = [("sync", "自动同步头像"), ("default", "使用平台图标"), ("custom", "使用自定义头像")]
        for (id, title) in avatarModes {
            modes.addItem(withTitle: title)
            modes.lastItem?.representedObject = id
        }
        modes.selectItem(at: avatarModes.firstIndex(where: { $0.0 == account.avatarMode }) ?? 0)
        let avatar = AvatarPickerButton(frame: NSRect(x: 0, y: 0, width: 220, height: 28))
        avatar.title = "选择头像…"
        avatar.imageDataURL = account.customAvatar
        avatar.onPick = { [weak modes] in modes?.selectItem(withTitle: "使用自定义头像") }
        let stack = NSStackView(views: [name, note, useProfile, modes, avatar])
        stack.orientation = .vertical
        alert.accessoryView = stack
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let selectedMode = modes.selectedItem?.representedObject as? String ?? "sync"
            guard selectedMode != "custom" || AvatarPolicy.isValidDataURL(avatar.imageDataURL) else {
                showError(NSError(domain: "NativeAvatar", code: 5, userInfo: [NSLocalizedDescriptionKey: "请先选择一张有效头像。"]))
                return
            }
            try runtime.store.edit(id: id, name: name.stringValue, note: note.stringValue, useProfileName: useProfile.state == .on, avatarMode: selectedMode, customAvatar: avatar.imageDataURL)
            reloadChrome()
        } catch { showError(error) }
    }

    @objc private func syncAccount(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        runtime.syncProfile(for: id) { [weak self] result in
            if case .failure(let err) = result { self?.showError(err) }
            else { self?.reloadChrome() }
        }
    }

    @objc private func pauseAccount(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        do { try runtime.pauseAccount(id) } catch { showError(error) }
    }

    @objc private func moveAccountUp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        do { try runtime.store.moveSidebarAccount(id: id, direction: "up", showArchived: runtime.store.ui.showArchived, selected: runtime.selectedAccountId) } catch { showError(error) }
        reloadChrome()
    }

    @objc private func moveAccountDown(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        do { try runtime.store.moveSidebarAccount(id: id, direction: "down", showArchived: runtime.store.ui.showArchived, selected: runtime.selectedAccountId) } catch { showError(error) }
        reloadChrome()
    }

    @objc private func toggleHide(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        do { try runtime.store.toggleArchive(id: id) } catch { showError(error) }
        reloadChrome()
    }

    @objc private func clearData(_ sender: NSMenuItem) { confirmDataRemoval(sender, removeEntry: false) }
    @objc private func deleteAccount(_ sender: NSMenuItem) { confirmDataRemoval(sender, removeEntry: true) }
    private func confirmDataRemoval(_ sender: NSMenuItem, removeEntry: Bool) {
        guard let id = sender.representedObject as? UUID, let account = try? runtime.store.get(id), let number = runtime.store.accountNumber(for: id) else { return }
        setBusy(true)
        let alert = NSAlert()
        alert.messageText = "\(removeEntry ? "删除账号" : "清除登录") #\(number) \(account.displayName)？"
        alert.informativeText = "仅处理该原生对照版账号的资料。"
        alert.addButton(withTitle: "取消"); alert.addButton(withTitle: "确认")
        guard alert.runModal() == .alertSecondButtonReturn else { setBusy(false); return }
        runtime.clearAccountData(id: id) { [weak self] result in
            guard let self else { return }
            defer { self.setBusy(false) }
            do {
                try result.get()
                if removeEntry { try self.runtime.removeClearedAccount(id) }
                else { self.runtime.select(accountId: id) }
                self.reloadChrome(); self.layoutWebArea()
            } catch { self.showError(error) }
        }
    }

}

extension NSColor {
    static func fromHex(_ hex: String) -> NSColor {
        var cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        return NSColor(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }
}
