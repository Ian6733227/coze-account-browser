import AppKit
import Security
import WebKit
import NativeCompareCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: MainWindowController?
    private var instanceLock: SingleInstanceLock?
    private var controlServer: ControlServer?
    var runtime: AppRuntime?
    private var shutdownNonce: String?
    private var selfTestRunner: SelfTestRunner?
    private var testExitCode: Int32?
    private let qaUpdate: QAUpdateProcess.WindowReadiness?
    private let qaRestart: QAUpdateProcess.RestartFixture?
    private var approvedRestart: QAUpdateProcess.RestartFixture?

    init(qaUpdate: QAUpdateProcess.WindowReadiness? = nil, qaRestart: QAUpdateProcess.RestartFixture? = nil) {
        self.qaUpdate = qaUpdate
        self.qaRestart = qaRestart
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        do {
            let config = try SharedConfig.load()
            let launch = LaunchConfiguration.shared
            let benchLaunch = try BenchDriver.validateLaunchEnvironment(
                bundleId: Bundle.main.bundleIdentifier ?? "",
                identity: config.identity,
                dataRoot: launch.dataRoot
            )
            if benchLaunch.malformed {
                throw NSError(domain: "Bench", code: 2, userInfo: [NSLocalizedDescriptionKey: "基准模式参数无效"])
            }
            if launch.synthetic || launch.selfTest || benchLaunch.mode {
                guard launch.dataRoot != nil, (Bundle.main.bundleIdentifier ?? "").hasPrefix(config.identity.bundleId + ".qa.") else {
                    throw NSError(domain: "NativeQA", code: 1, userInfo: [NSLocalizedDescriptionKey: "自检必须使用独立测试包和指定的新资料目录"])
                }
            }
            let root = qaUpdate?.root ?? qaRestart?.root ?? launch.dataRoot ?? DataPaths.defaultRoot(identity: config.identity)
            let paths = try DataPaths(root: root, identity: config.identity)
            try paths.ensureRoot()
            instanceLock = SingleInstanceLock(url: paths.lockFile)
            guard instanceLock?.tryAcquire() == true else {
                presentAlert("已有原生对照版实例正在运行（同一资料目录）。")
                NSApp.terminate(nil)
                return
            }
            let store = try AccountStore(paths: paths, config: config)
            if benchLaunch.mode {
                try BenchDriver.seedAccounts(store: store, wanted: benchLaunch.accounts)
            }
            let synthetic = launch.synthetic || launch.selfTest || benchLaunch.mode || qaUpdate != nil || qaRestart != nil
            let externalFixture: URL?
            if let updateRoot = qaRestart?.root ?? qaUpdate?.root {
                guard let fixture = UpdateQADownloadContract(markerURL: updateRoot.appendingPathComponent("qa-download.marker")) else {
                    throw UpdateError.manifestRejected("合成更新网页来源无效")
                }
                externalFixture = fixture.allowedOrigin
            } else {
                externalFixture = benchLaunch.mode ? benchLaunch.url : (launch.selfTest ? launch.fixtureOrigin : nil)
            }
            let runtime = try AppRuntime(
                paths: paths,
                config: config,
                store: store,
                synthetic: synthetic,
                externalFixture: externalFixture,
                benchFixture: benchLaunch.mode ? benchLaunch.url : nil
            )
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
            if let qaUpdate {
                markUpdatedWindowReady(qaUpdate, runtime: runtime)
            } else if let qaRestart, let controller = windowController {
                exerciseUpdateMenu(qaRestart, controller: controller, runtime: runtime)
            } else if benchLaunch.mode, let output = benchLaunch.output {
                let driver = try BenchDriver(runtime: runtime, output: output, accountCount: benchLaunch.accounts, fixtureBase: benchLaunch.url!)
                driver.run { [weak self] code in
                    self?.testExitCode = code
                    NSApp.terminate(nil)
                }
            } else if launch.selfTest {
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

    private func exerciseUpdateMenu(_ fixture: QAUpdateProcess.RestartFixture, controller: MainWindowController, runtime: AppRuntime) {
        controller.offerUpdateRestart(version: fixture.plan.version) { [weak self] in
            self?.approvedRestart = fixture
        }
        Task { @MainActor in
            do {
                let accounts = runtime.store.orderedAccounts()
                guard accounts.count > 1 else { throw UpdateError.manifestRejected("合成更新测试账号不足") }
                let selected = accounts[1].id
                runtime.select(accountId: selected)
                let home = runtime.navigationHome(platform: accounts[1].platform ?? "coze", accountId: selected)
                guard let session = runtime.sessionById(selected),
                      session.openTab(url: home.absoluteString + "&update-tab=1"),
                      let extraTabId = session.activeTabId else { throw UpdateError.manifestRejected("旧窗口未创建测试副页") }
                let limit = ProcessInfo.processInfo.systemUptime + 20
                while ProcessInfo.processInfo.systemUptime < limit {
                    if let web = runtime.sessionById(selected)?.currentWebView(), !web.isLoading,
                       (try? await web.evaluateJavaScript("Boolean(window.__NATIVE_FIXTURE__)")) as? Bool == true { break }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                guard ProcessInfo.processInfo.systemUptime < limit else { throw UpdateError.manifestRejected("旧窗口测试网页未就绪") }
                guard let web = session.currentWebView() else { throw UpdateError.manifestRejected("旧窗口测试副页已关闭") }
                let value = String(decoding: try JSONEncoder().encode(fixture.plan.nonce), as: UTF8.self)
                _ = try await web.evaluateJavaScript("""
                    localStorage.setItem("update-session-proof", \(value));
                    document.cookie = "update_session=" + encodeURIComponent(\(value)) + ";path=/;max-age=600;SameSite=Lax";
                    true;
                    """)
                guard try await hasUpdateSessionProof(web, nonce: fixture.plan.nonce) else {
                    throw UpdateError.manifestRejected("旧窗口未保存测试会话的网页资料")
                }
                let cancelled = await controller.exerciseUpdateRestart(approve: false) == false
                guard cancelled, approvedRestart == nil, !FileManager.default.fileExists(atPath: fixture.planFile.path),
                      !FileManager.default.fileExists(atPath: fixture.plan.shutdown) else {
                    throw UpdateError.manifestRejected("取消后不应提交更新计划")
                }
                try AtomicFileWriter.write(Data(selected.uuidString.utf8), to: fixture.root.appendingPathComponent("menu-selection.txt"))
                try AtomicFileWriter.write(Data(extraTabId.utf8), to: fixture.root.appendingPathComponent("menu-tab.txt"))
                guard await controller.exerciseUpdateRestart(approve: true), approvedRestart != nil else {
                    throw UpdateError.manifestRejected("合成更新确认按钮没有触发安装")
                }
            } catch { presentAlert(error.localizedDescription) }
            NSApp.terminate(nil)
        }
    }

    private func markUpdatedWindowReady(_ update: QAUpdateProcess.WindowReadiness, runtime: AppRuntime) {
        Task { @MainActor in
            do {
                let limit = ProcessInfo.processInfo.systemUptime + 20
                var ready = false
                while ProcessInfo.processInfo.systemUptime < limit {
                    if windowController?.window?.isVisible == true, let id = runtime.selectedAccountId,
                       let web = runtime.sessionById(id)?.currentWebView(),
                       !web.isLoading, web.url?.host == "127.0.0.1",
                       (try? await web.evaluateJavaScript("Boolean(window.__NATIVE_FIXTURE__)")) as? Bool == true,
                       FileManager.default.fileExists(atPath: runtime.paths.controlSocket.path) {
                        ready = true
                        break
                    }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                guard ready else { throw UpdateError.manifestRejected("合成更新后窗口未就绪") }
                let oldSelection = try String(contentsOf: update.root.appendingPathComponent("menu-selection.txt"), encoding: .utf8)
                let oldTab = try String(contentsOf: update.root.appendingPathComponent("menu-tab.txt"), encoding: .utf8)
                guard let selected = runtime.selectedAccountId, selected.uuidString == oldSelection,
                      let session = runtime.sessionById(selected), session.activeTabId == oldTab,
                      session.exportResume(accountId: selected).tabs.count == 2,
                      let web = session.currentWebView(), try await hasUpdateSessionProof(web, nonce: update.plan.nonce) else {
                    throw UpdateError.manifestRejected("更新后未恢复旧窗口选中的账号与网页状态")
                }
                try update.record()
                let result = update.root.appendingPathComponent("result.json")
                while !FileManager.default.fileExists(atPath: result.path), ProcessInfo.processInfo.systemUptime < limit + 15 {
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                testExitCode = FileManager.default.fileExists(atPath: result.path) ? 0 : 1
            } catch { presentAlert(error.localizedDescription) }
            NSApp.terminate(nil)
        }
    }

    private func hasUpdateSessionProof(_ web: WKWebView, nonce: String) async throws -> Bool {
        let value = String(decoding: try JSONEncoder().encode(nonce), as: UTF8.self)
        let result = try await web.evaluateJavaScript("""
            localStorage.getItem("update-session-proof") === \(value) &&
            document.cookie.split("; ").includes("update_session=" + encodeURIComponent(\(value)))
            """)
        return result as? Bool == true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        do {
            if let runtime, let nonce = shutdownNonce {
                try runtime.prepareQuit(nonce: nonce) {
                    if let approvedRestart { try approvedRestart.launchAfterSaving(paths: runtime.paths) }
                }
            }
        } catch {
            presentAlert("退出保存未完成：\(error.localizedDescription)")
            return qaRestart == nil ? .terminateCancel : .terminateNow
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
        if LaunchConfiguration.shared.synthetic || LaunchConfiguration.shared.selfTest || qaUpdate != nil || qaRestart != nil {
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
