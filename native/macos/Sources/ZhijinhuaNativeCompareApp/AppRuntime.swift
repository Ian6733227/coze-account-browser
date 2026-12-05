import AppKit
import WebKit
import NativeCompareCore

final class AppRuntime: BrowserControlState {
    let paths: DataPaths
    let config: SharedConfig
    let store: AccountStore
    private(set) var selectedAccountId: UUID?
    var sidebarCollapsed: Bool { store.ui.sidebarCollapsed }
    var isBusy = false

    let synthetic: Bool
    let benchCompareMode: Bool
    private let benchFixtureBase: URL?
    private let fixtureServer: SyntheticFixtureServer?
    let fixtureOrigin: URL?
    private var sessions: [UUID: AccountSession] = [:]
    private var lastSelectedByPlatform: [String: UUID] = [:]
    private var refreshTimer: Timer?
    private var profileTimer: Timer?
    private var refreshCoalesceWorkItem: DispatchWorkItem?
    private var refreshInFlight = false
    weak var windowController: MainWindowController?

    init(paths: DataPaths, config: SharedConfig, store: AccountStore, synthetic: Bool, externalFixture: URL? = nil, benchFixture: URL? = nil) throws {
        self.paths = paths
        self.config = config
        self.store = store
        self.synthetic = synthetic
        self.benchCompareMode = benchFixture != nil
        self.benchFixtureBase = benchFixture
        if synthetic, let externalFixture {
            guard externalFixture.scheme == "http", externalFixture.host == "127.0.0.1",
                  let port = externalFixture.port, (1024...65535).contains(port),
                  externalFixture.query == nil, externalFixture.fragment == nil,
                  externalFixture.user == nil, externalFixture.password == nil,
                  ["", "/"].contains(externalFixture.path) else {
                throw URLError(.badURL)
            }
            fixtureServer = nil
            fixtureOrigin = externalFixture
        } else if synthetic {
            let server = SyntheticFixtureServer()
            try server.start()
            fixtureServer = server
            fixtureOrigin = server.baseURL
        } else {
            fixtureServer = nil
            fixtureOrigin = nil
        }
        bootstrapAllAccounts()
        scheduleRefreshTimer()
        profileTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            guard let self, !self.isBusy else { return }
            for id in self.sessions.keys {
                self.syncProfile(for: id, automatic: true) { _ in }
            }
        }
    }

    func bootstrapAllAccounts() {
        let startup = store.startupSelection()
        selectedAccountId = startup?.accountId
        for account in store.orderedAccounts() where !account.archived {
            guard !store.isPaused(account.id) else { continue }
            let session = session(for: account)
            let platform = account.platform ?? "coze"
            let home = navigationHome(platform: platform, accountId: account.id)
            if benchCompareMode {
                session.ensurePrimaryLoaded(url: home.absoluteString, platform: platform)
            } else if let saved = store.ui.webResume.first(where: { $0.accountId == account.id }), !saved.tabs.isEmpty {
                session.restoreTabs(from: saved, baseResolver: { navigationHome(platform: platform, accountId: account.id) })
            } else if account.id == startup?.accountId {
                let url = startup?.url.map { synthetic ? home.absoluteString : $0 } ?? home.absoluteString
                session.ensurePrimaryLoaded(url: url, platform: platform)
            } else {
                session.ensurePrimaryLoaded(url: home.absoluteString, platform: platform)
            }
        }
        if let selectedAccountId {
            if benchCompareMode {
                for (id, session) in sessions { session.setSelected(id == selectedAccountId) }
                windowController?.layoutWebArea()
            } else {
                select(accountId: selectedAccountId)
            }
        }
    }

    func navigationHome(platform: String, accountId: UUID) -> URL {
        if let benchFixtureBase {
            var comp = URLComponents(url: benchFixtureBase, resolvingAgainstBaseURL: false)!
            let basePath = comp.path.hasSuffix("/") ? comp.path : comp.path + "/"
            comp.path = basePath + "bench/home"
            comp.queryItems = [URLQueryItem(name: "account", value: accountId.uuidString.lowercased())]
            return comp.url!
        }
        if let fixtureOrigin {
            var url = URLComponents(url: fixtureOrigin.appendingPathComponent("fixture/home"), resolvingAgainstBaseURL: false)!
            url.queryItems = [URLQueryItem(name: "platform", value: platform),
                              URLQueryItem(name: "account", value: accountId.uuidString.lowercased())]
            return url.url!
        }
        let home = config.platforms[platform]?.home ?? config.platforms["coze"]!.home
        return URL(string: home)!
    }

    func session(for account: AccountRecord) -> AccountSession {
        if let existing = sessions[account.id] { return existing }
        let session = AccountSession(
            accountId: account.id,
            platform: account.platform ?? "coze",
            paths: paths,
            config: config,
            syntheticBase: fixtureOrigin
        )
        session.onChange = { [weak self] in
            self?.windowController?.reloadChrome()
        }
        session.onReady = { [weak self] in
            self?.syncProfile(for: account.id, automatic: true) { _ in }
        }
        sessions[account.id] = session
        return session
    }

    func accountHomes() -> [String: String] {
        if let fixtureOrigin { return config.platforms.mapValues { _ in fixtureOrigin.absoluteString } }
        return config.platforms.mapValues(\.home)
    }

    func select(accountId: UUID) {
        guard let account = try? store.get(accountId) else { return }
        let platform = account.platform ?? "coze"
        if !config.matchesPlatform(account: account, view: store.ui.platformView) {
            do { try store.setPlatformView(platform) }
            catch { windowController?.showError(error); return }
        }
        if store.isPaused(accountId) {
            let home = navigationHome(platform: platform, accountId: accountId).absoluteString
            try? store.setPaused(accountId, paused: false)
            session(for: account).resume(homeURL: home, platform: platform)
        }
        let home = navigationHome(platform: platform, accountId: accountId)
        session(for: account).ensurePrimaryLoaded(url: home.absoluteString, platform: platform)
        selectedAccountId = accountId
        lastSelectedByPlatform[platform] = accountId
        for (id, session) in sessions { session.setSelected(id == accountId) }
        if let url = session(for: account).activeURL {
            try? store.setResume(accountId: accountId, url: url.absoluteString)
        }
        windowController?.reloadChrome()
        windowController?.layoutWebArea()
    }

    func setPlatformView(_ view: String) throws {
        try store.setPlatformView(view)
        if let selectedAccountId, let account = try? store.get(selectedAccountId),
           config.matchesPlatform(account: account, view: view) {
            windowController?.reloadChrome()
            return
        }
        let visible = store.orderedAccounts().filter { !$0.archived && config.matchesPlatform(account: $0, view: view) }
        if let next = visible.first(where: { $0.id == lastSelectedByPlatform[view] }) ?? visible.first {
            select(accountId: next.id)
        } else {
            selectedAccountId = nil
            for session in sessions.values { session.setSelected(false) }
            windowController?.reloadChrome()
            windowController?.layoutWebArea()
        }
    }

    func openPage(accountId: UUID, url: String) -> [String: AnyCodable] {
        let account = try! store.get(accountId)
        let session = session(for: account)
        let created = session.openTab(url: url)
        select(accountId: accountId)
        windowController?.restoreAndFocus()
        return [
            "effect": AnyCodable(created ? "navigation_started" : "existing_page_selected"),
            "accountId": AnyCodable(accountId.uuidString),
            "pageId": AnyCodable(session.activeTabId ?? "")
        ]
    }

    func openAll() {
        for account in store.orderedAccounts() where !account.archived && !store.isPaused(account.id) {
            let platform = account.platform ?? "coze"
            let home = navigationHome(platform: platform, accountId: account.id).absoluteString
            session(for: account).ensurePrimaryLoaded(url: home, platform: platform)
        }
        windowController?.restoreAndFocus()
    }

    func setSidebarCollapsed(_ collapsed: Bool) {
        do { try store.setSidebarCollapsed(collapsed) } catch { windowController?.showError(error) }
        windowController?.applySidebarLayout()
    }

    func snapshot(version: String) -> [String: AnyCodable] {
        let accounts: [[String: Any]] = store.accounts.enumerated().map { index, account in
            let session = sessions[account.id]
            let err: Any = session?.lastError.map { $0 as Any } ?? NSNull()
            return [
                "number": index + 1,
                "id": account.id.uuidString,
                "platform": account.platform ?? "coze",
                "name": account.displayName,
                "archived": account.archived,
                "selected": account.id == selectedAccountId,
                "running": session?.isRunning ?? false,
                "paused": store.isPaused(account.id),
                "loading": session?.isLoading ?? false,
                "crashed": false,
                "error": err
            ]
        }
        var pages: [[String: Any]] = []
        if let selectedAccountId, let session = sessions[selectedAccountId] {
            pages = session.tabSnapshots(platform: (try? store.get(selectedAccountId).platform) ?? "coze")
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
        guard !isBusy, !refreshInFlight else { return }
        refreshCoalesceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isBusy else { return }
            self.refreshInFlight = true
            defer { self.refreshInFlight = false }
            for (id, session) in self.sessions where !self.store.isPaused(id) && session.isRunning {
                session.reloadAllTabs(skipIfLoading: true)
            }
        }
        refreshCoalesceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func persistWebState() throws {
        let states = sessions.compactMap { id, session -> AccountWebResume? in
            guard session.isRunning else { return nil }
            return session.exportResume(accountId: id)
        }
        try store.saveWebResume(states)
    }

    func prepareQuit(nonce: String?, beforeClosing: () throws -> Void = {}) throws {
        try persistWebState()
        if let nonce { try ShutdownReceiptWriter.write(paths: paths, nonce: nonce) }
        try beforeClosing()
        refreshTimer?.invalidate()
        profileTimer?.invalidate()
        for session in sessions.values { session.teardown() }
    }

    func pauseAccount(_ id: UUID) throws {
        sessions[id]?.pause()
        try store.setPaused(id, paused: true)
        try persistWebState()
        windowController?.layoutWebArea()
    }

    func removeClearedAccount(_ id: UUID) throws {
        try store.remove(id: id)
        guard selectedAccountId == id || selectedAccountId == nil else { return }
        selectedAccountId = nil
        if let next = store.orderedAccounts().first(where: { !$0.archived }) { select(accountId: next.id) }
    }

    func closePage(accountId: UUID, tabId: String) {
        sessions[accountId]?.closeTab(tabId)
        windowController?.layoutWebArea()
    }

    func clearAccountData(id: UUID, completion: @escaping (Result<Void, Error>) -> Void) {
        guard store.accounts.contains(where: { $0.id == id }) else { completion(.failure(StoreError.notFound)); return }
        let session = sessions.removeValue(forKey: id)
        session?.teardown()
        // WebKit can retain a closing web view and its store during native callbacks.
        // Clear the contents of this identified profile even while WebKit retains it.
        let dataStore = WKWebsiteDataStore(forIdentifier: id)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        func clear(remainingPasses: Int) {
            dataStore.removeData(ofTypes: types, modifiedSince: .distantPast) {
                dataStore.httpCookieStore.getAllCookies { cookies in
                    dataStore.fetchDataRecords(ofTypes: types) { records in
                        if cookies.isEmpty && records.isEmpty {
                            completion(.success(()))
                        } else if remainingPasses > 1 {
                            // A closing page may finish a write after the first clear.
                            // Recheck this same detached store after the completed operation.
                            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) {
                                clear(remainingPasses: remainingPasses - 1)
                            }
                        } else {
                            completion(.failure(NSError(domain: "NativeCompare.AccountData", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "该账号仍有网页资料，清除未完成。"])))
                        }
                    }
                }
            }
        }
        clear(remainingPasses: 3)
    }

    func syncProfile(for accountId: UUID, automatic: Bool = false, completion: @escaping (Result<Void, Error>) -> Void) {
        guard let account = try? store.get(accountId), let session = sessions[accountId] else { completion(.failure(StoreError.notFound)); return }
        if automatic && (isBusy || account.archived || !session.isRunning || (!account.useProfileName && account.avatarMode != "sync")) {
            completion(.success(())); return
        }
        let platform = account.platform ?? "coze"
        session.syncProfile(platform: platform, synthetic: synthetic) { [weak self, weak session] name, avatarURL in
            guard let self, let session, self.sessions[accountId] === session,
                  let current = try? self.store.get(accountId), let name, !name.isEmpty else { completion(.success(())); return }
            let save: (String?) -> Void = { [weak self, weak session] avatar in
                guard let self, let session, self.sessions[accountId] === session,
                      let latest = try? self.store.get(accountId) else { completion(.success(())); return }
                let value = avatar ?? latest.profile.avatar
                guard latest.profile.name != name || latest.profile.avatar != value else { completion(.success(())); return }
                do {
                    try self.store.profile(id: accountId, name: name, avatar: value)
                    self.windowController?.reloadChrome(); completion(.success(()))
                } catch { completion(.failure(error)) }
            }
            guard current.avatarMode == "sync", let text = avatarURL, let url = URL(string: text), !self.synthetic else { save(nil); return }
            let fetch = AvatarFetch(platform: platform)
            fetch.start(url: url) { avatar in save(avatar) }
        }
    }

    func scheduleRefreshTimer(testInterval: TimeInterval? = nil) {
        refreshTimer?.invalidate()
        let minutes = store.ui.refreshMinutes
        guard minutes > 0 else { return }
        let fixtureInterval = synthetic ? testInterval : nil
        refreshTimer = Timer.scheduledTimer(withTimeInterval: fixtureInterval ?? TimeInterval(minutes * 60), repeats: fixtureInterval == nil) { [weak self] _ in
            self?.refreshAllOpenPages()
        }
    }

    func attachAllWebViews(to container: NSView) {
        for (_, session) in sessions { session.attach(to: container) }
    }

    func sessionById(_ id: UUID) -> AccountSession? { sessions[id] }

    func forEachSession(_ block: (AccountSession) -> Void) {
        for session in sessions.values { block(session) }
    }
}
