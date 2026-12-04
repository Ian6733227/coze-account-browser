import AppKit
import WebKit
import UniformTypeIdentifiers
import NativeCompareCore

final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let runtime: AppRuntime
    private let sidebar = NSTableView(frame: .zero)
    private let scroll = NSScrollView()
    private let webHost = NSView()
    private let tabStrip = NSSegmentedControl()
    private let footer = NSStackView()
    private var shield: ModalShieldView?
    private var sidebarWidthConstraint: NSLayoutConstraint!
    private var helpController: HelpWindowController?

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
        let toolbar = makeToolbar()
        let body = NSStackView()
        body.orientation = .horizontal
        body.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.documentView = sidebar
        sidebar.headerView = nil
        sidebar.delegate = self
        sidebar.dataSource = self
        sidebar.doubleAction = #selector(doubleClickAccount)
        sidebar.target = self
        sidebarWidthConstraint = scroll.widthAnchor.constraint(equalToConstant: runtime.sidebarCollapsed ? 72 : 260)
        let right = NSStackView()
        right.orientation = .vertical
        tabStrip.segmentCount = 0
        tabStrip.target = self
        tabStrip.action = #selector(tabChanged)
        webHost.translatesAutoresizingMaskIntoConstraints = false
        webHost.wantsLayer = true
        right.addArrangedSubview(tabStrip)
        right.addArrangedSubview(webHost)
        footer.orientation = .horizontal
        footer.spacing = 8
        let refresh = NSButton(title: "刷新", target: self, action: #selector(refreshAll))
        let more = NSButton(title: "更多", target: self, action: #selector(moreMenu(_:)))
        footer.addArrangedSubview(refresh)
        footer.addArrangedSubview(more)
        body.addArrangedSubview(scroll)
        body.addArrangedSubview(right)
        root.addArrangedSubview(toolbar)
        root.addArrangedSubview(body)
        root.addArrangedSubview(footer)
        NSLayoutConstraint.activate([sidebarWidthConstraint, webHost.heightAnchor.constraint(greaterThanOrEqualToConstant: 400)])
        runtime.attachAllWebViews(to: webHost)
    }

    private func makeToolbar() -> NSView {
        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 8
        let platform = NSPopUpButton()
        platform.addItem(withTitle: "全部")
        platform.item(at: 0)?.representedObject = "all"
        for (id, def) in runtime.config.platforms.sorted(by: { $0.key < $1.key }) {
            platform.addItem(withTitle: def.label)
            platform.lastItem?.representedObject = id
        }
        platform.target = self
        platform.action = #selector(platformChanged(_:))
        let add = NSButton(title: "添加", target: self, action: #selector(addAccount))
        let hidden = NSButton(title: "显示隐藏", target: self, action: #selector(toggleHidden))
        hidden.setButtonType(.switch)
        hidden.state = runtime.store.ui.showArchived ? .on : .off
        let theme = NSPopUpButton()
        for (id, t) in runtime.config.themes.sorted(by: { $0.key < $1.key }) {
            theme.addItem(withTitle: t.label)
            theme.lastItem?.representedObject = id
        }
        theme.target = self
        theme.action = #selector(themeChanged(_:))
        let refreshTimer = NSPopUpButton()
        [(0, "自动刷新：关"), (15, "15分"), (30, "30分"), (60, "60分"), (1440, "24时")].forEach {
            refreshTimer.addItem(withTitle: $0.1)
            refreshTimer.lastItem?.representedObject = $0.0
        }
        refreshTimer.target = self
        refreshTimer.action = #selector(refreshTimerChanged(_:))
        bar.addArrangedSubview(platform)
        bar.addArrangedSubview(add)
        bar.addArrangedSubview(hidden)
        bar.addArrangedSubview(theme)
        bar.addArrangedSubview(refreshTimer)
        return bar
    }

    func reloadChrome() { sidebar.reloadData(); reloadTabs() }
    func layoutWebArea() {
        runtime.attachAllWebViews(to: webHost)
        if let id = runtime.selectedAccountId {
            runtime.session(for: try! runtime.store.get(id)).attach(to: webHost)
        }
        reloadTabs()
    }

    func applySidebarLayout() {
        sidebarWidthConstraint.constant = runtime.sidebarCollapsed ? 72 : 260
        reloadChrome()
    }

    func applyTheme() {
        let themeId = runtime.store.ui.theme
        let theme = runtime.config.themes[themeId] ?? runtime.config.themes["classic"]!
        window?.appearance = theme.scheme == "dark" ? NSAppearance(named: .darkAqua) : NSAppearance(named: .aqua)
        window?.contentView?.layer?.backgroundColor = NSColor.fromHex(theme.colors["surface"] ?? "#fff").cgColor
        scroll.layer?.backgroundColor = NSColor.fromHex(theme.colors["sidebar"] ?? "#f7f7f5").cgColor
        runtime.forEachSession { session in
            session.currentWebView()?.underPageBackgroundColor = NSColor.fromHex(theme.colors["surface"] ?? "#fff")
        }
    }

    private func reloadTabs() {
        tabStrip.segmentCount = 0
        guard let id = runtime.selectedAccountId, let session = runtime.sessionById(id) else { return }
        let snaps = session.tabSnapshots(platform: (try? runtime.store.get(id).platform) ?? "coze")
        for (idx, snap) in snaps.enumerated() {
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

    func presentError(_ error: Error) {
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
        do { try runtime.store.setPlatformView(view) } catch { presentError(error) }
        reloadChrome()
    }

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        guard let theme = sender.selectedItem?.representedObject as? String else { return }
        do { try runtime.store.setTheme(theme) } catch { presentError(error) }
        applyTheme()
    }

    @objc private func refreshTimerChanged(_ sender: NSPopUpButton) {
        guard let minutes = sender.selectedItem?.representedObject as? Int else { return }
        do { try runtime.store.setRefreshMinutes(minutes); runtime.scheduleRefreshTimer() } catch { presentError(error) }
    }

    @objc private func toggleHidden(_ sender: NSButton) {
        do { try runtime.store.setShowArchived(sender.state == .on) } catch { presentError(error) }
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
        } catch { presentError(error) }
    }

    @objc private func moreMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: "帮助", action: #selector(openHelp), keyEquivalent: "")
        menu.addItem(withTitle: "教程视频", action: #selector(openTutorial), keyEquivalent: "")
        menu.addItem(withTitle: "工具目录（可选）", action: #selector(openCatalog), keyEquivalent: "")
        menu.addItem(.separator())
        let unified = menu.addItem(withTitle: "统一登录（敬请期待）", action: nil, keyEquivalent: "")
        unified.isEnabled = false
        menu.addItem(withTitle: "检查更新", action: #selector(checkUpdate), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc private func openHelp() {
        helpController = HelpWindowController()
        helpController?.showWindow(nil)
    }

    @objc private func openTutorial() { HelpWindowController().showTutorial() }

    @objc private func openCatalog() {
        if let url = URL(string: "https://www.zhijinhua.cn/") { NSWorkspace.shared.open(url) }
    }

    @objc private func checkUpdate() {
        if UpdateVerifier.checkFeedPublished(config: UpdateVerifier.loadUpdateConfig()) {
            presentError(NSError(domain: "NativeCompare", code: 0, userInfo: [NSLocalizedDescriptionKey: "原生通道已配置；安装需正常退出后由 helper 执行。"]))
        } else {
            presentError(NSError(domain: "NativeCompare", code: 0, userInfo: [NSLocalizedDescriptionKey: "原生对照版更新尚未发布。"]))
        }
    }

    @objc private func tabChanged() { /* selection handled by segment index in future */ }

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
            case "=": session.applyZoom((session.currentWebView()?.pageZoom ?? 1) * 1.1); return
            case "-": session.applyZoom(max(0.5, (session.currentWebView()?.pageZoom ?? 1) * 0.9)); return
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
        let text = NSTextField(labelWithString: runtime.sidebarCollapsed ? "#\(number)" : "#\(number) \(account.displayName)")
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        if let icon = AppResourceLocator.platformIcon(platform: account.platform ?? "coze") {
            let image = NSImageView(image: icon)
            image.frame = NSRect(x: 4, y: 4, width: 20, height: 20)
            cell.addSubview(image)
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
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
        menu.addItem(withTitle: "上移", action: #selector(moveUp(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: "下移", action: #selector(moveDown(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: account.archived ? "取消隐藏" : "隐藏", action: #selector(toggleHide(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: "仅清除登录…", action: #selector(clearData(_:)), keyEquivalent: "").representedObject = account.id
        menu.addItem(withTitle: "删除账号…", action: #selector(deleteAccount(_:)), keyEquivalent: "").representedObject = account.id
        return menu
    }

    @objc private func doubleClickAccount() {
        guard sidebar.selectedRow >= 0, sidebar.selectedRow < visibleAccounts.count else { return }
        let item = NSMenuItem()
        item.representedObject = visibleAccounts[sidebar.selectedRow].id
        editAccount(item)
    }

    @objc private func editAccount(_ sender: NSMenuItem) {
        let id = (sender.representedObject as? UUID) ?? visibleAccounts[sidebar.selectedRow].id
        guard let account = try? runtime.store.get(id) else { return }
        setBusy(true)
        defer { setBusy(false) }
        let alert = NSAlert()
        alert.messageText = "编辑账号 #\(runtime.store.accountNumber(for: id) ?? 0)"
        let name = NSTextField(string: account.name)
        let note = NSTextField(string: account.note)
        let useProfile = NSButton(checkboxWithTitle: "使用网页昵称", target: nil, action: nil)
        useProfile.state = account.useProfileName ? .on : .off
        let stack = NSStackView(views: [name, note, useProfile])
        stack.orientation = .vertical
        alert.accessoryView = stack
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try runtime.store.edit(id: id, name: name.stringValue, note: note.stringValue, useProfileName: useProfile.state == .on, avatarMode: nil, customAvatar: nil)
            reloadChrome()
        } catch { presentError(error) }
    }

    @objc private func syncAccount(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        runtime.syncProfile(for: id) { [weak self] result in
            if case .failure(let err) = result { self?.presentError(err) }
            else { self?.reloadChrome() }
        }
    }

    @objc private func pauseAccount(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        do { try runtime.pauseAccount(id) } catch { presentError(error) }
    }

    @objc private func moveUp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        do { try runtime.store.moveSidebarAccount(id: id, direction: "up", showArchived: runtime.store.ui.showArchived, selected: runtime.selectedAccountId) } catch { presentError(error) }
        reloadChrome()
    }

    @objc private func moveDown(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        do { try runtime.store.moveSidebarAccount(id: id, direction: "down", showArchived: runtime.store.ui.showArchived, selected: runtime.selectedAccountId) } catch { presentError(error) }
        reloadChrome()
    }

    @objc private func toggleHide(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        do { try runtime.store.toggleArchive(id: id) } catch { presentError(error) }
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
            } catch { self.presentError(error) }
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