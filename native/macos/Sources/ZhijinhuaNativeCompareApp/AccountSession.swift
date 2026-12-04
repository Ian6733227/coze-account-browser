import AppKit
import WebKit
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

final class AccountSession: NSObject, WKNavigationDelegate, WKUIDelegate {
    let accountId: UUID
    private let dataStore: WKWebsiteDataStore
    private var tabs: [AccountTab] = []
    private(set) var activeTabId: String?
    private(set) var isPaused = false
  private(set) var lastError: String?
    private let config: SharedConfig

    var isRunning: Bool { !tabs.isEmpty && !isPaused }
    var isLoading: Bool { tabs.contains { $0.webView.isLoading } }

    init(accountId: UUID, paths: DataPaths, config: SharedConfig) {
        self.accountId = accountId
        self.config = config
        self.dataStore = WKWebsiteDataStore(forIdentifier: accountId)
        super.init()
    }

    func ensurePrimaryLoaded(_ url: String) {
        if tabs.isEmpty {
            loadPrimary(url: url)
        }
    }

    func loadPrimary(url: String) {
        guard tabs.isEmpty else { return }
        let tab = makeTab(primary: true)
        tabs.append(tab)
        activeTabId = tab.id
        tab.webView.load(URLRequest(url: URL(string: url)!))
    }

    func openTab(url: String) -> Bool {
        if let existing = tabs.first(where: { normalize($0.webView.url?.absoluteString) == normalize(url) }) {
            activeTabId = existing.id
            return false
        }
        let tab = makeTab(primary: tabs.isEmpty)
        tabs.append(tab)
        activeTabId = tab.id
        tab.webView.load(URLRequest(url: URL(string: url)!))
        return true
    }

    func setVisible(_ visible: Bool) {
        for tab in tabs {
            tab.webView.isHidden = !visible || tab.id != activeTabId
        }
        if visible, let activeTabId, let tab = tabs.first(where: { $0.id == activeTabId }) {
            tab.webView.isHidden = false
        }
    }

    func visibleWebViews(in bounds: NSRect) -> [WKWebView] {
        tabs.map { tab in
            tab.webView.frame = bounds
            return tab.webView
        }
    }

    func activeWebView() -> WKWebView? {
        guard let activeTabId else { return tabs.first?.webView }
        return tabs.first(where: { $0.id == activeTabId })?.webView
    }

    func tabSnapshots() -> [[String: Any]] {
        tabs.map { tab in
            var location: String?
            if let url = tab.webView.url {
                let platform = "coze"
                location = URLPolicy.safeResumeURL(url.absoluteString, platform: platform)
            }
            return [
                "id": tab.id,
                "primary": tab.primary,
                "active": tab.id == activeTabId,
                "location": location as Any,
                "loading": tab.webView.isLoading,
                "crashed": false,
                "error": tab.webView.url == nil ? lastError as Any : NSNull()
            ]
        }
    }

    func reloadAllTabs() {
        for tab in tabs where !tab.webView.isLoading {
            tab.webView.reload()
        }
    }

    func pause() {
        isPaused = true
        for tab in tabs { tab.webView.stopLoading() }
        tabs.removeAll()
        activeTabId = nil
    }

    func resume(homeURL: String) {
        isPaused = false
        loadPrimary(url: homeURL)
    }

    func teardown() {
        for tab in tabs { tab.webView.stopLoading() }
        tabs.removeAll()
    }

    func runProfileScript(completion: @escaping (String?, String?) -> Void) {
        guard let webView = activeWebView() else { completion(nil, nil); return }
        let platform = "coze"
        guard let script = config.profileScripts[platform] else { completion(nil, nil); return }
        webView.evaluateJavaScript(script) { result, _ in
            if let dict = result as? [String: Any] {
                let name = dict["name"] as? String
                let avatarURL = dict["avatarURL"] as? String
                completion(name, avatarURL)
            } else {
                completion(nil, nil)
            }
        }
    }

    private func makeTab(primary: Bool) -> AccountTab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        let tab = AccountTab(id: UUID().uuidString, webView: webView, primary: primary)
        return tab
    }

    private func normalize(_ value: String?) -> String? {
        guard let value, let url = URL(string: value) else { return nil }
        return url.path
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url, URLPolicy.denyNavigation(url) {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            _ = openTab(url: url.absoluteString)
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        lastError = error.localizedDescription
    }
}