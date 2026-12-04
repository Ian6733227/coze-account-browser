import AppKit
import Security
import NativeCompareCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: MainWindowController?
    private var instanceLock: SingleInstanceLock?
    private var controlServer: ControlServer?
    var runtime: AppRuntime?
    private var shutdownNonce: String?
    private var selfTestRunner: SelfTestRunner?
    private var testExitCode: Int32?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        do {
            let config = try SharedConfig.load()
            let launch = LaunchConfiguration.shared
            if launch.synthetic || launch.selfTest {
                guard launch.dataRoot != nil, (Bundle.main.bundleIdentifier ?? "").hasPrefix(config.identity.bundleId + ".qa.") else {
                    throw NSError(domain: "NativeQA", code: 1, userInfo: [NSLocalizedDescriptionKey: "自检必须使用独立测试包和指定的新资料目录"])
                }
            }
            let root = launch.dataRoot ?? DataPaths.defaultRoot(identity: config.identity)
            let paths = try DataPaths(root: root, identity: config.identity)
            try paths.ensureRoot()
            instanceLock = SingleInstanceLock(url: paths.lockFile)
            guard instanceLock?.tryAcquire() == true else {
                presentAlert("已有原生对照版实例正在运行（同一资料目录）。")
                NSApp.terminate(nil)
                return
            }
            let store = try AccountStore(paths: paths, config: config)
            let synthetic = launch.synthetic || launch.selfTest
            let runtime = try AppRuntime(paths: paths, config: config, store: store, synthetic: synthetic, externalFixture: launch.selfTest ? launch.fixtureOrigin : nil)
            self.runtime = runtime
            shutdownNonce = UUID().uuidString
            let token = randomControlToken()
            let dispatcher = ControlDispatcher(store: store, config: config, version: config.identity.version, browser: runtime)
            dispatcher.isBusy = { [weak runtime] in runtime?.isBusy ?? false }
            dispatcher.performOnBrowser = { work in
                if Thread.isMainThread { return try work() }
                var output: Result<[String: AnyCodable], Error>!
                DispatchQueue.main.sync {
                    output = Result { try work() }
                }
                return try output.get()
            }
            let server = ControlServer(paths: paths, token: token, dispatcher: dispatcher)
            try server.start()
            controlServer = server
            windowController = MainWindowController(runtime: runtime)
            windowController?.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            if launch.selfTest {
                let manifest = launch.qaManifestPath ?? paths.root.appendingPathComponent("self-test-results.json")
                let runner = SelfTestRunner(runtime: runtime, paths: paths, manifestPath: manifest, restartProbe: launch.restartProbe)
                selfTestRunner = runner
                runner.run { [weak self] code in
                    self?.testExitCode = code
                    NSApp.terminate(nil)
                }
            }
        } catch {
            presentAlert(error.localizedDescription)
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        do {
            if let runtime, let nonce = shutdownNonce {
                try runtime.prepareQuit(nonce: nonce)
            }
        } catch {
            presentAlert("退出保存未完成：\(error.localizedDescription)")
            return .terminateCancel
        }
        controlServer?.stop()
        instanceLock?.release()
        return .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowController?.restoreAndFocus()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let code = testExitCode { exit(code) }
    }

    private func presentAlert(_ message: String) {
        if LaunchConfiguration.shared.synthetic || LaunchConfiguration.shared.selfTest {
            testExitCode = 1
            fputs("NATIVE_SYNTHETIC_ERROR: \(message)\n", stderr)
            return
        }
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