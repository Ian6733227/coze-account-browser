import AppKit
import WebKit

final class HelpWindowController: NSWindowController, NSWindowDelegate {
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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) { NSApp.stopModal() }

    func showTutorial() {
        guard let url = AppResourceLocator.url(name: "tutorial", ext: "mp4", subdirectory: "help") else { return }
        NSWorkspace.shared.open(url)
    }
}