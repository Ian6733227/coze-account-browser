import AppKit
import Security
import NativeCompareCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: MainWindowController?
    private var instanceLock: SingleInstanceLock?
    private var controlServer: ControlServer?
    var runtime: AppRuntime?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        do {
            let config = try SharedConfig.load()
            let root = RuntimeOptions.shared.dataRoot ?? DataPaths.defaultRoot(identity: config.identity)
            let paths = try DataPaths(root: root, identity: config.identity)
            instanceLock = SingleInstanceLock(url: paths.lockFile)
            guard instanceLock?.tryAcquire() == true else {
                presentAlert("已有原生对照版实例正在运行（同一资料目录）。")
                NSApp.terminate(nil)
                return
            }
            let store = try AccountStore(paths: paths, config: config)
            let runtime = AppRuntime(paths: paths, config: config, store: store)
            self.runtime = runtime
            let token = randomControlToken()
            let dispatcher = ControlDispatcher(store: store, config: config, version: config.identity.version, browser: runtime)
            dispatcher.isBusy = { [weak runtime] in runtime?.isBusy ?? false }
            let server = ControlServer(paths: paths, token: token, dispatcher: dispatcher)
            try server.start()
            controlServer = server
            windowController = MainWindowController(runtime: runtime)
            windowController?.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
        } catch {
            presentAlert(error.localizedDescription)
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        runtime?.prepareQuit()
        controlServer?.stop()
        instanceLock?.release()
        return .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let window = windowController?.window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }

    private func presentAlert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "智进化 AI 聚合工作台 · 原生对照版"
        alert.informativeText = message
        alert.runModal()
    }

    private func randomControlToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

enum RuntimeOptions {
    static let shared = RuntimeOptions()
    var dataRoot: URL?
    private init() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--data-root"), idx + 1 < args.count {
            dataRoot = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
        }
    }
}