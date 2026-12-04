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
            let tab = makeTab(primary: state.primary, platform: platform)
            tabs.append(tab)
            let url = URL(string: state.url) ?? baseResolver()
            tab.webView.load(URLRequest(url: url))
        }
        activeTabId = saved.activeTabId ?? tabs.first?.id
        layoutTabs()
    }

    func exportResume(accountId: UUID) -> AccountWebResume {
        AccountWebResume(
            accountId: accountId,
            tabs: tabs.map { TabResumeState(tabId: $0.id, url: $0.webView.url?.absoluteString ?? "", primary: $0.primary) },
            activeTabId: activeTabId
        )
    }

    @discardableResult
    func openTab(url: String) -> Bool {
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
        guard let idx = tabs.firstIndex(where: { $0.id == tabId }) else { return }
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
    }

    func applyZoom(_ factor: CGFloat) {
        currentWebView()?.pageZoom = factor
    }

    func goBack() { currentWebView()?.goBack() }
    func goForward() { currentWebView()?.goForward() }
    func reload() { currentWebView()?.reload() }

    func syncProfile(platform: String, synthetic: Bool, completion: @escaping (String?, String?) -> Void) {
        guard let webView = currentWebView() else { completion(nil, nil); return }
        if synthetic, let base = syntheticBase {
            let profileURL = base.appendingPathComponent("/fixture/profile/\(platform)")
            webView.load(URLRequest(url: profileURL))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion("合成昵称-\(platform)", base.appendingPathComponent("/fixture/avatar.png").absoluteString)
            }
            return
        }
        guard let script = config.profileScripts[platform] else { completion(nil, nil); return }
        webView.evaluateJavaScript(script) { result, _ in
            if let dict = result as? [String: Any] {
                completion(dict["name"] as? String, dict["avatarURL"] as? String)
            } else { completion(nil, nil) }
        }
    }

    private func makeTab(primary: Bool, platform: String) -> AccountTab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        if #available(macOS 11.3, *) { webView.configuration.defaultWebpagePreferences.allowsContentJavaScript = true }
        let tab = AccountTab(id: UUID().uuidString, webView: webView, primary: primary)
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
            if syntheticBase != nil, url.host != "127.0.0.1" && url.host != "localhost" {
                decisionHandler(.cancel)
                return
            }
            if URLPolicy.denyNavigation(url) {
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        configuration.websiteDataStore = dataStore
        let popup = WKWebView(frame: webView.frame, configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        let tab = AccountTab(id: UUID().uuidString, webView: popup, primary: false)
        tabs.append(tab)
        activeTabId = tab.id
        if let host = hostContainer { host.addSubview(popup); layoutTabs(visibleAccount: true) }
        return popup
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        if syntheticBase != nil, let fixture = syntheticBase?.appendingPathComponent("/fixture/sample-upload.bin") {
            try? Data("fixture".utf8).write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sample-upload.bin"))
            let temp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sample-upload.bin")
            completionHandler([temp])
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

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let dest = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(suggestedFilename)
        completionHandler(dest)
    }
}