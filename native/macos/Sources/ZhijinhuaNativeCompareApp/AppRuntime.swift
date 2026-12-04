import AppKit
import WebKit
import NativeCompareCore

final class AppRuntime: BrowserControlState {
    let paths: DataPaths
    let config: SharedConfig
    let store: AccountStore
    private(set) var selectedAccountId: UUID?
    var sidebarCollapsed: Bool { store.ui.sidebarCollapsed }
    var isBusy: Bool = false

    private var sessions: [UUID: AccountSession] = [:]
    private var refreshTimer: Timer?
    private var refreshCoalesceWorkItem: DispatchWorkItem?

    weak var windowController: MainWindowController?

    init(paths: DataPaths, config: SharedConfig, store: AccountStore) {
        self.paths = paths
        self.config = config
        self.store = store
        bootstrapSessions()
        scheduleRefreshTimer()
    }

    func bootstrapSessions() {
        let startup = store.startupSelection()
        for account in store.orderedAccounts() where !account.archived {
            let session = session(for: account)
            if account.id == startup?.accountId {
                selectedAccountId = account.id
            }
        }
        if let startup, let session = sessions[startup.accountId], !accountIsPaused(startup.accountId) {
            let platform = (try? store.get(startup.accountId)).flatMap { $0.platform } ?? "coze"
            let home = config.platforms[platform]?.home ?? config.platforms["coze"]!.home
            let url = startup.url ?? home
            session.loadPrimary(url: url)
        } else if selectedAccountId == nil {
            selectedAccountId = store.orderedAccounts().first(where: { !$0.archived })?.id
        }
        if let selectedAccountId { sessions[selectedAccountId]?.setVisible(true) }
    }

    func session(for account: AccountRecord) -> AccountSession {
        if let existing = sessions[account.id] { return existing }
        let session = AccountSession(accountId: account.id, paths: paths, config: config)
        sessions[account.id] = session
        return session
    }

    func accountHomes() -> [String: String] { config.platforms.mapValues(\.home) }

    func select(accountId: UUID) {
        guard sessions[accountId] != nil else { return }
        for (id, session) in sessions {
            session.setVisible(id == accountId)
        }
        selectedAccountId = accountId
        windowController?.reloadSidebar()
        windowController?.layoutWebViews()
    }

    func openPage(accountId: UUID, url: String) -> [String: AnyCodable] {
        let session = sessions[accountId] ?? session(for: try! store.get(accountId))
        let created = session.openTab(url: url)
        select(accountId: accountId)
        return [
            "effect": AnyCodable(created ? "navigation_started" : "existing_page_selected"),
            "accountId": AnyCodable(accountId.uuidString),
            "pageId": AnyCodable(session.activeTabId ?? "")
        ]
    }

    func openAll() {
        for account in store.orderedAccounts() where !account.archived {
            let platform = account.platform ?? "coze"
            let home = config.platforms[platform]?.home ?? config.platforms["coze"]!.home
            if !accountIsPaused(account.id) {
                session(for: account).ensurePrimaryLoaded(home)
            }
        }
    }

    func setSidebarCollapsed(_ collapsed: Bool) {
        try? store.setSidebarCollapsed(collapsed)
        windowController?.applySidebarLayout()
    }

    func snapshot(version: String) -> [String: AnyCodable] {
        let accounts: [[String: Any]] = store.accounts.enumerated().map { index, account in
            let session = sessions[account.id]
            return [
                "number": index + 1,
                "id": account.id.uuidString,
                "platform": account.platform ?? "coze",
                "name": account.displayName,
                "archived": account.archived,
                "selected": account.id == selectedAccountId,
                "running": session?.isRunning ?? false,
                "paused": accountIsPaused(account.id),
                "loading": session?.isLoading ?? false,
                "crashed": false,
                "error": session?.lastError as Any
            ]
        }
        var pages: [[String: Any]] = []
        if let selectedAccountId, let session = sessions[selectedAccountId] {
            pages = session.tabSnapshots()
        }
        return [
            "protocolVersion": AnyCodable(1),
            "version": AnyCodable(version),
            "endpointVersion": AnyCodable(NativeCompareMetadata.ipcEndpointVersion),
            "selected": AnyCodable(selectedAccountId?.uuidString ?? ""),
            "sidebarCollapsed": AnyCodable(sidebarCollapsed),
            "accounts": AnyCodable(accounts),
            "pages": AnyCodable(pages)
        ]
    }

    func refreshAllOpenPages() {
        guard !isBusy else { return }
        refreshCoalesceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            for (id, session) in self.sessions where !self.accountIsPaused(id) && session.isRunning {
                session.reloadAllTabs()
            }
        }
        refreshCoalesceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func prepareQuit() {
        refreshTimer?.invalidate()
        for session in sessions.values { session.teardown() }
    }

    func accountIsPaused(_ id: UUID) -> Bool {
        sessions[id]?.isPaused ?? false
    }

    func pauseAccount(_ id: UUID) {
        sessions[id]?.pause()
        windowController?.layoutWebViews()
    }

    func resumeAccount(_ id: UUID, homeURL: String) {
        let session = session(for: try! store.get(id))
        session.resume(homeURL: homeURL)
        windowController?.layoutWebViews()
    }

    func clearAccountData(id: UUID) throws {
        sessions[id]?.teardown()
        sessions.removeValue(forKey: id)
        let profileDir = paths.sessionDirectory(accountId: id)
        if FileManager.default.fileExists(atPath: profileDir.path) {
            let sem = DispatchSemaphore(value: 0)
            WKWebsiteDataStore.remove(forIdentifier: id) { sem.signal() }
            sem.wait()
        }
    }

    private func scheduleRefreshTimer() {
        refreshTimer?.invalidate()
        let minutes = store.ui.refreshMinutes
        guard minutes > 0 else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(minutes * 60), repeats: true) { [weak self] _ in
            self?.refreshAllOpenPages()
        }
    }
}