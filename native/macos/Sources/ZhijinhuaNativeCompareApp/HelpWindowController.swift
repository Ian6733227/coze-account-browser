import AppKit
import WebKit

final class HelpWindowController: NSWindowController, NSWindowDelegate {
    private var helpView: WKWebView?
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "使用帮助"
        window.delegate = self
        guard let file = AppResourceLocator.helpIndexURL() else { return }
        let configuration = WKWebViewConfiguration(); configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: window.contentView!.bounds, configuration: configuration)
        web.autoresizingMask = [.width, .height]
        web.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        window.contentView?.addSubview(web)
        helpView = web
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        if NSApp.modalWindow === window { NSApp.stopModal() }
    }

    @MainActor
    func hasLoadedTutorialHelp() async -> Bool {
        guard let web = helpView, web.url?.isFileURL == true, !web.isLoading else { return false }
        return await withCheckedContinuation { result in
            web.evaluateJavaScript("document.title.includes('使用帮助') && document.querySelector('video')?.getAttribute('src') === 'tutorial.mp4'") { value, error in
                result.resume(returning: error == nil && value as? Bool == true)
            }
        }
    }

    func showTutorial() {
        guard let url = AppResourceLocator.url(name: "tutorial", ext: "mp4", subdirectory: "help") else { return }
        NSWorkspace.shared.open(url)
    }
}
