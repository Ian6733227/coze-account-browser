import AppKit
import WebKit
import UniformTypeIdentifiers
import NativeCompareCore

final class AccountTab {
    let id: String
    let webView: WKWebView
    var primary: Bool
    init(id: String, webView: WKWebView, primary: Bool) {
        self.id = id
        self.webView = webView
        self.primary = primary
    }
}

final class AccountSession: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let accountId: UUID
    let platform: String
    private let paths: DataPaths
    var onChange: (() -> Void)?
    var onReady: (() -> Void)?
    private var profileSyncInFlight = false
    private let dataStore: WKWebsiteDataStore
    private var tabs: [AccountTab] = []
    private(set) var activeTabId: String?
    private(set) var isPaused = false
    private(set) var lastError: String?
    private let config: SharedConfig
    private let syntheticBase: URL?
    private weak var hostContainer: NSView?
    private var visibleAccount = false
    var activeURL: URL? { currentWebView()?.url }

    var isRunning: Bool { !tabs.isEmpty && !isPaused }
    var isLoading: Bool { tabs.contains { $0.webView.isLoading } }

    init(accountId: UUID, platform: String, paths: DataPaths, config: SharedConfig, syntheticBase: URL?) {
        self.accountId = accountId
        self.paths = paths
        self.platform = platform
        self.config = config
        self.syntheticBase = syntheticBase
        self.dataStore = WKWebsiteDataStore(forIdentifier: accountId)
        super.init()
    }

    func attach(to container: NSView) {
        hostContainer = container
        for tab in tabs where tab.webView.superview == nil {
            container.addSubview(tab.webView)
        }
        layoutTabs()
    }

    func ensurePrimaryLoaded(url: String, platform: String) {
        if tabs.isEmpty { loadPrimary(url: url, platform: platform) }
    }

    func loadPrimary(url: String, platform: String) {
        guard tabs.isEmpty else { return }
        let tab = makeTab(primary: true, platform: platform)
        tabs.append(tab)
        activeTabId = tab.id
        tab.webView.load(URLRequest(url: URL(string: url)!))
        layoutTabs()
    }

    func restoreTabs(from saved: AccountWebResume, baseResolver: () -> URL) {
        guard tabs.isEmpty else { return }
        for state in saved.tabs {
            let tab = makeTab(primary: state.primary, platform: platform, id: state.tabId)
            tabs.append(tab)
            let url = syntheticBase != nil ? baseResolver() : (URLPolicy.safeResumeURL(state.url, platform: platform).flatMap(URL.init(string:)) ?? baseResolver())
            tab.webView.load(URLRequest(url: url))
        }
        activeTabId = saved.activeTabId ?? tabs.first?.id
        layoutTabs()
    }

    func exportResume(accountId: UUID) -> AccountWebResume {
        AccountWebResume(
            accountId: accountId,
            tabs: tabs.map { TabResumeState(tabId: $0.id, url: $0.webView.url.flatMap { URLPolicy.safeResumeURL($0.absoluteString, platform: platform) } ?? "", primary: $0.primary) },
            activeTabId: activeTabId
        )
    }

    @discardableResult
    func openTab(url: String) -> Bool {
        guard tabs.count < 32 else { lastError = "该账号页面过多，请先关闭不用的页面。"; return false }
        if let existing = tabs.first(where: { $0.webView.url?.absoluteString == url }) {
            activeTabId = existing.id
            layoutTabs()
            return false
        }
        let tab = makeTab(primary: tabs.isEmpty, platform: platform)
        tabs.append(tab)
        activeTabId = tab.id
        tab.webView.load(URLRequest(url: URL(string: url)!))
        layoutTabs()
        return true
    }

    func closeTab(_ tabId: String) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabId }), !tabs[idx].primary else { return }
        let tab = tabs.remove(at: idx)
        tab.webView.removeFromSuperview()
        if activeTabId == tabId { activeTabId = tabs.last?.id }
        layoutTabs()
    }

    func setSelected(_ selected: Bool) {
        visibleAccount = selected
        layoutTabs()
    }

    func tabSnapshots(platform: String) -> [[String: Any]] {
        tabs.map { tab in
            var location: Any = NSNull()
            if let url = tab.webView.url?.absoluteString {
                location = URLPolicy.safeResumeURL(url, platform: platform).map { $0 as Any } ?? NSNull()
            }
            return [
                "id": tab.id,
                "primary": tab.primary,
                "active": tab.id == activeTabId,
                "location": location,
                "loading": tab.webView.isLoading,
                "crashed": false,
                "error": tab.webView.url == nil ? lastError.map { $0 as Any } ?? NSNull() : NSNull()
            ]
        }
    }

    func reloadAllTabs(skipIfLoading: Bool) {
        for tab in tabs {
            if skipIfLoading && tab.webView.isLoading { continue }
            tab.webView.reload()
        }
    }

    func pause() {
        isPaused = true
        for tab in tabs { tab.webView.stopLoading(); tab.webView.removeFromSuperview() }
        tabs.removeAll()
        activeTabId = nil
    }

    func resume(homeURL: String, platform: String) {
        isPaused = false
        loadPrimary(url: homeURL, platform: platform)
    }

    func teardown() {
        for tab in tabs { tab.webView.stopLoading(); tab.webView.removeFromSuperview() }
        tabs.removeAll()
        activeTabId = nil
    }

    func applyZoom(_ factor: CGFloat) {
        currentWebView()?.pageZoom = factor
    }

    func goBack() { currentWebView()?.goBack() }
    func goForward() { currentWebView()?.goForward() }
    func reload() { currentWebView()?.reload() }

    func syncProfile(platform: String, synthetic: Bool, completion: @escaping (String?, String?) -> Void) {
        guard !profileSyncInFlight, let webView = currentWebView(), !webView.isLoading,
              let script = config.profileScripts[platform] else { completion(nil, nil); return }
        if !synthetic {
            guard let url = webView.url, let home = URL(string: config.platforms[platform]?.home ?? ""),
                  url.scheme == "https", url.port == nil, url.host == home.host else { completion(nil, nil); return }
        }
        profileSyncInFlight = true
        webView.callAsyncJavaScript("return await (" + script + ");", arguments: [:], in: nil, in: .page) { [weak self] result in
            self?.profileSyncInFlight = false
            if case .success(let value) = result, let profile = value as? [String: Any] {
                completion(profile["name"] as? String, profile["avatarURL"] as? String)
            } else { completion(nil, nil) }
        }
    }

    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        activeTabId = tabs[index].id; layoutTabs(); onChange?()
    }
    func navigateCurrent(to url: URL) {
        if let web = currentWebView() { web.load(URLRequest(url: url)) }
        else { ensurePrimaryLoaded(url: url.absoluteString, platform: platform) }
    }
    func applyPreferredAppearance(_ dark: Bool) {
        for tab in tabs { tab.webView.appearance = NSAppearance(named: dark ? .darkAqua : .aqua) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        lastError = nil
        onChange?()
        if webView === currentWebView() { onReady?() }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        lastError = error.localizedDescription; onChange?()
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        lastError = "网页进程已退出，请重新打开。"; onChange?()
    }

    private func makeTab(primary: Bool, platform: String, id: String = UUID().uuidString) -> AccountTab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        // Keep inactive account pages running until the user pauses the account.
        configuration.preferences.inactiveSchedulingPolicy = .none
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        if #available(macOS 11.3, *) { webView.configuration.defaultWebpagePreferences.allowsContentJavaScript = true }
        let tab = AccountTab(id: id, webView: webView, primary: primary)
        return tab
    }

    func currentWebView() -> WKWebView? {
        guard let activeTabId else { return tabs.first?.webView }
        return tabs.first(where: { $0.id == activeTabId })?.webView
    }

    private func layoutTabs(visibleAccount override: Bool? = nil) {
        guard let host = hostContainer else { return }
        let bounds = host.bounds
        for tab in tabs {
            if tab.webView.superview == nil { host.addSubview(tab.webView) }
            tab.webView.frame = bounds
            tab.webView.autoresizingMask = [.width, .height]
            let show = (override ?? visibleAccount) && tab.id == activeTabId
            tab.webView.isHidden = !show
            tab.webView.alphaValue = show ? 1 : 0.01
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url {
            if let base = syntheticBase, (url.scheme != base.scheme || url.host != base.host || url.port != base.port) {
                decisionHandler(.cancel)
                return
            }
            if URLPolicy.denyNavigation(url) {
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard tabs.count < 32 else { return nil }
        configuration.websiteDataStore = dataStore
        let popup = WKWebView(frame: webView.frame, configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        let tab = AccountTab(id: UUID().uuidString, webView: popup, primary: false)
        tabs.append(tab)
        activeTabId = tab.id
        if let host = hostContainer { host.addSubview(popup); layoutTabs(visibleAccount: true) }
        onChange?()
        return popup
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        if syntheticBase != nil {
            let path = paths.root.appendingPathComponent("qa-upload-\(UUID().uuidString).txt")
            do { try Data("fixture-upload".utf8).write(to: path, options: .withoutOverwriting); completionHandler([path]) }
            catch { lastError = error.localizedDescription; completionHandler(nil) }
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseFiles = true
        panel.begin { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }

    @available(macOS 11.3, *)
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let http = navigationResponse.response as? HTTPURLResponse
        let disposition = http?.value(forHTTPHeaderField: "Content-Disposition")?.split(separator: ";").first
        let attachment = disposition?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "attachment"
        decisionHandler(attachment || (navigationResponse.isForMainFrame && !navigationResponse.canShowMIMEType) ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        if syntheticBase != nil {
            completionHandler(paths.root.appendingPathComponent("qa-download-\(UUID().uuidString).bin"))
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = URL(fileURLWithPath: suggestedFilename).lastPathComponent
        panel.begin { result in completionHandler(result == .OK ? panel.url : nil) }
    }
}
