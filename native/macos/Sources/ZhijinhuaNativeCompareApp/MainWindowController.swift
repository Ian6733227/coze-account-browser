import AppKit
import WebKit
import NativeCompareCore

final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let runtime: AppRuntime
    private let sidebarView = SidebarView()
    private let webContainer = NSView()
    private let footerBar = NSStackView()
    private let refreshButton = NSButton(title: "刷新", target: nil, action: nil)
    private let moreButton = NSButton(title: "更多", target: nil, action: nil)
    private var overlayShield: NSView?
    private var modalBusy = false

    init(runtime: AppRuntime) {
        self.runtime = runtime
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        runtime.windowController = self
        window.title = runtime.config.identity.displayName
        window.delegate = self
        window.minSize = NSSize(width: 900, height: 600)
        window.center()
        configureUI()
        applyTheme()
        reloadSidebar()
        layoutWebViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func configureUI() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true
        sidebarView.translatesAutoresizingMaskIntoConstraints = false
        webContainer.translatesAutoresizingMaskIntoConstraints = false
        footerBar.translatesAutoresizingMaskIntoConstraints = false
        footerBar.orientation = .horizontal
        footerBar.spacing = 8
        refreshButton.target = self
        refreshButton.action = #selector(refreshTapped)
        moreButton.target = self
        moreButton.action = #selector(moreTapped)
        footerBar.addArrangedSubview(refreshButton)
        footerBar.addArrangedSubview(moreButton)
        content.addSubview(sidebarView)
        content.addSubview(webContainer)
        content.addSubview(footerBar)
        let collapsed = runtime.sidebarCollapsed
        NSLayoutConstraint.activate([
            sidebarView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebarView.topAnchor.constraint(equalTo: content.topAnchor),
            sidebarView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebarView.widthAnchor.constraint(equalToConstant: collapsed ? 64 : 240),
            webContainer.leadingAnchor.constraint(equalTo: sidebarView.trailingAnchor),
            webContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            webContainer.topAnchor.constraint(equalTo: content.topAnchor),
            webContainer.bottomAnchor.constraint(equalTo: footerBar.topAnchor),
            footerBar.leadingAnchor.constraint(equalTo: sidebarView.trailingAnchor),
            footerBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            footerBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            footerBar.heightAnchor.constraint(equalToConstant: 36)
        ])
        sidebarView.onSelect = { [weak self] id in self?.runtime.select(accountId: id) }
        sidebarView.onContext = { [weak self] event, id in self?.showAccountMenu(event: event, accountId: id) }
    }

    func reloadSidebar() {
        let accounts = runtime.store.orderedAccounts().filter {
            runtime.config.matchesPlatform(account: $0, view: runtime.store.ui.platformView) &&
                (!$0.archived || $0.id == runtime.selectedAccountId)
        }
        sidebarView.render(accounts: accounts, numbers: runtime.store.accounts, collapsed: runtime.sidebarCollapsed, selected: runtime.selectedAccountId)
    }

    func layoutWebViews() {
        for sub in webContainer.subviews { sub.removeFromSuperview() }
        guard let selected = runtime.selectedAccountId else { return }
        let account = try? runtime.store.get(selected)
        _ = account
        let session = runtime.session(for: try! runtime.store.get(selected))
        let views = session.visibleWebViews(in: webContainer.bounds)
        for webView in views {
            webView.translatesAutoresizingMaskIntoConstraints = false
            webContainer.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
                webView.topAnchor.constraint(equalTo: webContainer.topAnchor),
                webView.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor)
            ])
        }
    }

    func applySidebarLayout() {
        reloadSidebar()
        if let width = sidebarView.constraints.first(where: { $0.firstAttribute == .width }) {
            width.constant = runtime.sidebarCollapsed ? 64 : 240
        }
        window?.layoutSubtreeIfNeeded()
    }

    func applyTheme() {
        let themeId = runtime.store.ui.theme
        let colors = runtime.config.themes[themeId]?.colors ?? runtime.config.themes["classic"]!.colors
        window?.contentView?.layer?.backgroundColor = NSColor.fromHex(colors["surface"] ?? "#ffffff").cgColor
        sidebarView.applyTheme(colors: colors)
    }

    @objc private func refreshTapped() { runtime.refreshAllOpenPages() }

    @objc private func moreTapped() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "帮助", action: #selector(openHelp), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "检查更新", action: #selector(checkUpdate), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "统一登录（敬请期待）", action: nil, keyEquivalent: ""))
        if let item = menu.item(at: 2) { item.isEnabled = false }
        if let view = moreButton.window?.contentView {
            let point = moreButton.convert(NSPoint(x: 0, y: moreButton.bounds.height), to: nil)
            menu.popUp(positioning: nil, at: point, in: view)
        }
    }

    @objc private func openHelp() { HelpPresenter.showHelp(runtime: runtime) }

    @objc private func checkUpdate() {
        guard let data = BundleResources.data(named: "update-native-config", extension: "json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if UpdateVerifier.checkFeedPublished(config: json) {
            let alert = NSAlert()
            alert.messageText = "原生更新通道已配置，完整下载安装需在本机用户确认后执行。"
            alert.runModal()
        } else {
            let alert = NSAlert()
            alert.messageText = "原生对照版更新通道尚未发布"
            alert.informativeText = "当前不会下载 Electron 更新包；请等待独立 native 发布说明。"
            alert.runModal()
        }
    }

    private func showAccountMenu(event: NSEvent, accountId: UUID) {
        let menu = NSMenu()
        menu.addItem(withTitle: "上移", action: #selector(moveUp(_:)), keyEquivalent: "").representedObject = accountId
        menu.addItem(withTitle: "下移", action: #selector(moveDown(_:)), keyEquivalent: "").representedObject = accountId
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "编辑", action: #selector(editAccount(_:)), keyEquivalent: "").representedObject = accountId
        menu.addItem(withTitle: "隐藏", action: #selector(hideAccount(_:)), keyEquivalent: "").representedObject = accountId
        menu.addItem(withTitle: "删除…", action: #selector(deleteAccount(_:)), keyEquivalent: "").representedObject = accountId
        NSMenu.popUpContextMenu(menu, with: event, for: sidebarView)
    }

    @objc private func moveUp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        try? runtime.store.moveSidebarAccount(id: id, direction: "up", showArchived: false, selected: runtime.selectedAccountId)
        reloadSidebar()
    }

    @objc private func moveDown(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        try? runtime.store.moveSidebarAccount(id: id, direction: "down", showArchived: false, selected: runtime.selectedAccountId)
        reloadSidebar()
    }

    @objc private func editAccount(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let account = try? runtime.store.get(id) else { return }
        presentEditor(account: account)
    }

    @objc private func hideAccount(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        try? runtime.store.toggleArchive(id: id)
        reloadSidebar()
    }

    @objc private func deleteAccount(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let account = try? runtime.store.get(id),
              let number = runtime.store.accountNumber(for: id) else { return }
        setBusy(true)
        let alert = NSAlert()
        alert.messageText = "确认删除账号 #\(number) \(account.name)？"
        alert.informativeText = "仅清除该账号的原生资料目录；不会影响其它账号或旧版 Electron 数据。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "删除")
        if alert.runModal() == .alertSecondButtonReturn {
            do {
                try runtime.clearAccountData(id: id)
                try runtime.store.remove(id: id)
            } catch {
                let fail = NSAlert()
                fail.messageText = "清除失败，账号条目仍保留以便恢复。"
                fail.informativeText = error.localizedDescription
                fail.runModal()
            }
        }
        setBusy(false)
        reloadSidebar()
        layoutWebViews()
    }

    private func presentEditor(account: AccountRecord) {
        setBusy(true)
        defer { setBusy(false) }
        let sheet = NSAlert()
        sheet.messageText = "编辑账号"
        let field = NSTextField(string: account.name)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        sheet.accessoryView = field
        sheet.addButton(withTitle: "保存")
        sheet.addButton(withTitle: "取消")
        if sheet.runModal() == .alertFirstButtonReturn {
            try? runtime.store.edit(id: account.id, name: field.stringValue, note: account.note, useProfileName: account.useProfileName, avatarMode: nil, customAvatar: nil)
            reloadSidebar()
        }
    }

    private func setBusy(_ busy: Bool) {
        modalBusy = busy
        runtime.isBusy = busy
        if busy {
            let shield = NSView(frame: webContainer.bounds)
            shield.wantsLayer = true
            shield.layer?.backgroundColor = NSColor.clear.cgColor
            shield.autoresizingMask = [.width, .height]
            webContainer.addSubview(shield)
            overlayShield = shield
        } else {
            overlayShield?.removeFromSuperview()
            overlayShield = nil
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        window?.miniaturize(nil)
        return false
    }
}

enum HelpPresenter {
    static func showHelp(runtime: AppRuntime) {
        let alert = NSAlert()
        alert.messageText = "使用帮助"
        alert.informativeText = "离线帮助资源位于 native/shared/assets-manifest.json 所引用的 embedded/ui/help。教程视频可按需从应用包内打开。"
        alert.runModal()
    }
}

extension NSColor {
    static func fromHex(_ hex: String) -> NSColor {
        var cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        if cleaned.count == 3 {
            cleaned = cleaned.map { "\($0)\($0)" }.joined()
        }
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = CGFloat((value >> 16) & 0xff) / 255
        let g = CGFloat((value >> 8) & 0xff) / 255
        let b = CGFloat(value & 0xff) / 255
        return NSColor(red: r, green: g, blue: b, alpha: 1)
    }
}