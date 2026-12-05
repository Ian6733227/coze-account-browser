import Foundation
import AppKit
import WebKit
import NativeCompareCore

/// Only runs in the explicitly synthetic, independently owned candidate root.
@MainActor final class SelfTestRunner {
    let runtime: AppRuntime
    let paths: DataPaths
    let manifestPath: URL
    private let restartProbe: Bool
    private var results: [[String: Any]] = []
    init(runtime: AppRuntime, paths: DataPaths, manifestPath: URL, restartProbe: Bool) {
        self.runtime = runtime; self.paths = paths; self.manifestPath = manifestPath
        self.restartProbe = restartProbe
    }
    func run(completion: @escaping (Int32) -> Void) {
        Task { @MainActor in
            do { try await exercise() }
            catch { record("harness_error", false, error.localizedDescription) }
            do {
                let payload: [String: Any] = ["ownedPaths": [paths.root.path, paths.controlDirectory.path],
                  "datastoreIds": runtime.store.accounts.map { $0.id.uuidString.lowercased() }, "results": results,
                  "scope": "synthetic runtime checks; interactive UI and updater acceptance are separate"]
                try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]).write(to: manifestPath)
            } catch { completion(1); return }
            completion(results.contains { ($0["ok"] as? Bool) != true } ? 1 : 0)
        }
    }
    private func record(_ name: String, _ ok: Bool, _ detail: String) {
        results.append(["case": name, "ok": ok, "detail": detail])
    }
    private func js(_ session: AccountSession, _ script: String) async throws -> Any? {
        guard let web = session.currentWebView() else { throw NSError(domain: "Harness", code: 1) }
        return try await withCheckedThrowingContinuation { continuation in
            web.evaluateJavaScript(script) { value, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: value) }
            }
        }
    }
    private func ipc(_ command: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
        let paths = self.paths
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do { continuation.resume(returning: try ControlClient.request(paths: paths, command: command, params: params, timeout: 5)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }
    private func exercise() async throws {
        guard runtime.synthetic else { throw NSError(domain: "Harness", code: 2) }
        let accounts = runtime.store.orderedAccounts().filter { !$0.archived && !runtime.store.isPaused($0.id) }
        guard accounts.count >= 2 else { throw NSError(domain: "Harness", code: 3) }
        var ready = false
        for _ in 0..<100 {
            ready = true
            for account in accounts {
                guard let session = runtime.sessionById(account.id), session.isRunning,
                      let state = try? await js(session, "JSON.stringify(window.__NATIVE_FIXTURE__ || null)"),
                      let text = state as? String, text.contains(account.id.uuidString.lowercased()) else { ready = false; break }
            }
            if ready { break }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        record("all_accounts_page_ready", ready, "expected \(accounts.count) real fixture navigations")
        if !ready { return }
        for account in accounts {
            let session = runtime.sessionById(account.id)!
            let id = account.id.uuidString.lowercased()
            let storage = try await js(session, "localStorage.getItem('native-compare.' + window.__NATIVE_FIXTURE__.platform + '.' + window.__NATIVE_FIXTURE__.account)") as? String
            let cookie = try await js(session, "document.cookie") as? String ?? ""
            record("isolation_\(runtime.store.accountNumber(for: account.id)!)", storage == id && cookie.contains("fixture_account=\(id)"), "cookie and localStorage match only this container")
            try await js(session, "localStorage.setItem('isolation-probe', '\(id)')")
        }
        for account in accounts {
            let actual = try await js(runtime.sessionById(account.id)!, "localStorage.getItem('isolation-probe')") as? String
            record("shared_origin_isolation_\(runtime.store.accountNumber(for: account.id)!)", actual == account.id.uuidString.lowercased(), "same key, same origin, separate data store")
        }
        let delayed = await sendDelayedInvalidFrame()
        record("cli_waits_for_delayed_client_frame", delayed, "the accepted socket remains open while the client prepares its request")
        let status = try await ipc("status")
        record("cli_status", status["ok"] as? Bool == true, "live socket roundtrip")
        let bad = try await ipc("switch", ["account": "not-a-real-account-名称🙂"])
        record("cli_bad_account", bad["ok"] as? Bool == false, "negative selector")
        runtime.windowController?.setBusy(true)
        let blocked = try await ipc("switch", ["account": "1"])
        let busyStatus = try await ipc("status")
        runtime.windowController?.setBusy(false)
        record("cli_modal_block", (blocked["error"] as? [String: Any])?["code"] as? String == "UI_BUSY" && busyStatus["ok"] as? Bool == true, "mutation refused, read allowed")
        try await exerciseCLIExecutable()
        let help = AppResourceLocator.helpIndexURL()
        record("packaged_help", help.map { FileManager.default.fileExists(atPath: $0.path) } ?? false, "actual asset exists")
        if runtime.fixtureOrigin != nil && LaunchConfiguration.shared.fixtureOrigin != nil {
            try await exercisePersistence(accounts)
        }
        if LaunchConfiguration.shared.fixtureOrigin != nil {
            try await verifyProfileNames(accounts)
        }
        if restartProbe {
            try await exerciseBackground(accounts)
            try await exerciseNativeChrome()
            try await exercisePopup(accounts[0])
            try await exercisePauseAndClear(accounts[0], unaffected: accounts[1])
            try await exerciseRefreshAll(accounts)
            try await exerciseRefreshAll(accounts, timed: true)
            try await exerciseBackgroundTabRefresh(accounts)
            try await exerciseDownload(accounts[0])
            try await exerciseAccountList(accounts)
        }
    }

    private func exerciseBackgroundTabRefresh(_ accounts: [AccountRecord]) async throws {
        let name = "refresh_background_account_primary_and_extra_tabs"
        let selection = runtime.selectedAccountId
        guard let account = accounts.first(where: { $0.id != selection }),
              let session = runtime.sessionById(account.id), let primary = session.currentWebView() else {
            record(name, false, "a running background account is required")
            return
        }
        let url = runtime.navigationHome(platform: account.platform ?? "coze", accountId: account.id)
        guard session.openTab(url: url.absoluteString + "&refresh-tab=1"),
              let extraId = session.activeTabId, let extra = session.currentWebView(), primary !== extra else {
            record(name, false, "background extra tab did not open")
            return
        }
        defer { session.closeTab(extraId) }
        func origin(_ web: WKWebView) async -> Double? {
            guard !web.isLoading, web.url?.host == "127.0.0.1",
                  (try? await web.evaluateJavaScript("Boolean(window.__NATIVE_FIXTURE__)")) as? Bool == true else { return nil }
            return (try? await web.evaluateJavaScript("performance.timeOrigin")) as? Double
        }
        let loadLimit = ProcessInfo.processInfo.systemUptime + 12
        while ProcessInfo.processInfo.systemUptime < loadLimit {
            if let primaryBefore = await origin(primary), let extraBefore = await origin(extra) {
                runtime.refreshAllOpenPages()
                let reloadLimit = ProcessInfo.processInfo.systemUptime + 12
                while ProcessInfo.processInfo.systemUptime < reloadLimit {
                    if let primaryAfter = await origin(primary), let extraAfter = await origin(extra),
                       primaryAfter != primaryBefore, extraAfter != extraBefore {
                        record(name, runtime.selectedAccountId == selection && session.activeTabId == extraId,
                               "both live fixture documents reloaded without selecting the background account")
                        return
                    }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        record(name, false, "primary or extra fixture document failed to reload")
    }

    private func sendDelayedInvalidFrame() async -> Bool {
        let path = paths.controlSocket.path
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                func exerciseSocket() -> Bool {
                    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
                    guard fd >= 0 else { return false }
                    defer { close(fd) }
                    var noSignal: Int32 = 1
                    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
                    var limit = timeval(tv_sec: 3, tv_usec: 0)
                    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
                    var address = sockaddr_un()
                    address.sun_family = sa_family_t(AF_UNIX)
                    _ = withUnsafeMutablePointer(to: &address.sun_path.0) { dst in
                        path.withCString { strncpy(dst, $0, 103) }
                    }
                    let connected = withUnsafePointer(to: &address) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
                        }
                    }
                    guard connected else { return false }
                    usleep(150_000)
                    let invalid = Array("{\"unexpected\":1}\n".utf8)
                    guard invalid.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == invalid.count else { return false }
                    var bytes = [UInt8](repeating: 0, count: 2048)
                    let count = read(fd, &bytes, bytes.count)
                    guard count > 0 else { return false }
                    return String(decoding: bytes.prefix(count), as: UTF8.self).contains("INVALID_REQUEST")
                }
                continuation.resume(returning: exerciseSocket())
            }
        }
    }

    private func exerciseBackground(_ accounts: [AccountRecord]) async throws {
        let targets = accounts.filter { $0.id != runtime.selectedAccountId }
        guard !targets.isEmpty else { record("background_pages_keep_working", false, "no background account"); return }
        let script = "({tick:window.__timerTicks||0,events:window.__bgEvents||0})"
        var before: [UUID: [String: Int]] = [:]
        for account in targets {
            if let session = runtime.sessionById(account.id) {
                before[account.id] = try await js(session, script) as? [String: Int]
            }
        }
        let previousSelection = runtime.selectedAccountId
        try await Task.sleep(nanoseconds: 5_000_000_000)
        var progressed = 0
        for account in targets {
            guard let session = runtime.sessionById(account.id), let initial = before[account.id],
                  let active = try await js(session, script) as? [String: Int],
                  active["tick", default: 0] > initial["tick", default: 0],
                  active["events", default: 0] > initial["events", default: 0] else { continue }
            progressed += 1
        }
        record("background_pages_keep_working", progressed == targets.count && previousSelection == runtime.selectedAccountId,
               "\(progressed)/\(targets.count) background accounts received stream data and ran timers")
    }

    private func exerciseNativeChrome() async throws {
        guard let controller = runtime.windowController, let window = controller.window else {
            record("native_window", false, "app window unavailable")
            return
        }
        let original = runtime.store.ui.theme
        record("native_sidebar_layout_at_three_widths", controller.verifySidebarWindowWidths(),
               "AppKit layout bounds for compact and expanded controls at widths 960, 1100 and 1440")
        record("native_platform_filter_selects_matching_live_view", try controller.verifyPlatformSelection(),
               "all platforms and each configured platform select a matching live account without recreating sessions")
        guard let dark = runtime.config.themes.first(where: { $0.value.scheme == "dark" })?.key else {
            record("native_dark_theme", false, "dark theme missing")
            return
        }
        try controller.chooseTheme(dark)
        let saved = try AccountStore(paths: paths, config: runtime.config).ui.theme
        record("native_dark_theme", window.appearance?.name == .darkAqua && saved == dark, "theme applied to the native window and persisted")
        try controller.chooseTheme(original)

        window.performClose(nil)
        for _ in 0..<20 where !window.isMiniaturized { try await Task.sleep(nanoseconds: 100_000_000) }
        let minimized = window.isMiniaturized
        controller.restoreAndFocus()
        for _ in 0..<20 where window.isMiniaturized { try await Task.sleep(nanoseconds: 100_000_000) }
        record("native_window_close_and_restore", minimized && !window.isMiniaturized && window.isVisible, "window closed into Dock and restored")

        let help = HelpWindowController()
        help.showWindow(nil)
        defer { help.close(); controller.restoreAndFocus() }
        for _ in 0..<50 {
            if await help.hasLoadedTutorialHelp() {
                record("native_offline_help", true, "loaded the packaged file and tutorial control")
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        record("native_offline_help", false, "help page did not load")
    }

    private func verifyProfileNames(_ accounts: [AccountRecord]) async throws {
        for account in accounts {
            let platform = account.platform ?? "coze"
            let expected = "合成昵称-" + platform
            for _ in 0..<60 {
                if (try runtime.store.get(account.id)).profile.name == expected { break }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            record("profile_reader_" + platform, (try runtime.store.get(account.id)).profile.name == expected,
                   "automatic page-ready callback used the platform reader against the local fixture")
        }
    }

    private func exercisePopup(_ account: AccountRecord) async throws {
        guard let session = runtime.sessionById(account.id), let web = session.currentWebView() else {
            throw NSError(domain: "Harness", code: 7)
        }
        let initial = session.tabSnapshots(platform: account.platform ?? "coze").count
        _ = try await js(session, "Boolean(window.open(location.pathname+location.search+'&popup=1', '_blank'))")
        let until = ProcessInfo.processInfo.systemUptime + 8
        var passed = false
        while ProcessInfo.processInfo.systemUptime < until {
            if let current = session.currentWebView(), current !== web, !current.isLoading,
               let value = try? await js(session, "Boolean(window.opener && window.opener.location.origin===location.origin && document.cookie.includes('fixture_account='))"),
               value as? Bool == true {
                passed = true
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let count = session.tabSnapshots(platform: account.platform ?? "coze").count
        record("popup_preserves_opener_and_container", passed && count == initial + 1, "same-origin auth-style popup")
        if let tab = session.activeTabId, count == initial + 1 { session.closeTab(tab) }
    }

    private func exercisePauseAndClear(_ account: AccountRecord, unaffected: AccountRecord) async throws {
        let values = try JSONDecoder().decode([String: String].self,
            from: Data(contentsOf: paths.root.appendingPathComponent("qa-persistence.json")))
        let marker = values[account.id.uuidString.lowercased()]
        let otherMarker = values[unaffected.id.uuidString.lowercased()]
        try runtime.pauseAccount(account.id)
        let released = runtime.sessionById(account.id)?.isRunning == false
        runtime.select(accountId: account.id)
        let resumed = try await readProbeWhenReady(account)
        record("pause_releases_view_and_reopens_saved_data", released && resumed == marker,
               "pause then reopen target, using the same WebKit store")
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            runtime.clearAccountData(id: account.id) { continuation.resume(with: $0) }
        }
        runtime.select(accountId: account.id)
        let cleared = try await readProbeWhenReady(account)
        let other = try await readProbeWhenReady(unaffected)
        record("clear_affects_only_target_store", cleared == nil && other == otherMarker,
               "temporary test store cleared and neighboring store preserved")
    }

    private func readProbeWhenReady(_ account: AccountRecord) async throws -> String? {
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let session = runtime.sessionById(account.id), session.isRunning,
               let state = try? await js(session, "window.__NATIVE_FIXTURE__?.account"),
               state as? String == account.id.uuidString.lowercased() {
                return try await js(session, "localStorage.getItem('cold-restart-proof')") as? String
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw NSError(domain: "Harness", code: 9)
    }

    private func exerciseRefreshAll(_ accounts: [AccountRecord], timed: Bool = false) async throws {
        let test = timed ? "timed_refresh_open_pages" : "refresh_all_open_pages"
        let previous = runtime.store.ui.refreshMinutes
        var original: [UUID: Double] = [:]
        for account in accounts {
            guard let session = runtime.sessionById(account.id), !session.isLoading,
                  let origin = try await js(session, "performance.timeOrigin") as? Double else {
                record(test, false, "fixture was not ready for refresh")
                return
            }
            original[account.id] = origin
        }
        defer {
            if timed {
                try? runtime.store.setRefreshMinutes(previous)
                runtime.scheduleRefreshTimer()
            }
        }
        if timed {
            try runtime.store.setRefreshMinutes(15)
            let saved = try AccountStore(paths: paths, config: runtime.config).ui.refreshMinutes
            guard saved == 15 else { record(test, false, "refresh setting did not persist"); return }
            runtime.scheduleRefreshTimer(testInterval: 0.5)
        } else {
            runtime.refreshAllOpenPages()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        var pending = Set(original.keys)
        while !pending.isEmpty && ProcessInfo.processInfo.systemUptime < deadline {
            for id in Array(pending) {
                guard let session = runtime.sessionById(id), !session.isLoading,
                      let origin = (try? await js(session, "performance.timeOrigin")) as? Double,
                      origin != original[id] else { continue }
                pending.remove(id)
            }
            if !pending.isEmpty { try await Task.sleep(nanoseconds: 100_000_000) }
        }
        record(test, pending.isEmpty, "\(original.count - pending.count)/\(original.count) fixture documents reloaded")
    }

    private func exerciseDownload(_ account: AccountRecord) async throws {
        guard let session = runtime.sessionById(account.id), let web = session.currentWebView(),
              let url = runtime.fixtureOrigin?.appendingPathComponent("fixture/download") else {
            record("attachment_download", false, "missing loopback fixture or web view")
            return
        }
        func outputs() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: paths.root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("qa-download-") }
        }
        let before = Set(try outputs())
        web.load(URLRequest(url: url))
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        let expected = Data("native-compare-download-fixture".utf8)
        while ProcessInfo.processInfo.systemUptime < deadline {
            if try outputs().contains(where: { !before.contains($0) && (try? Data(contentsOf: $0)) == expected }) {
                record("attachment_download", true, "downloaded attachment bytes match inside the test profile")
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        record("attachment_download", false, "expected bytes were not saved")
    }

    private func exerciseAccountList(_ accounts: [AccountRecord]) async throws {
        guard accounts.count >= 3 else { return }
        let current = runtime.selectedAccountId
        guard let target = accounts.first(where: { $0.id != current }) else { return }
        let before = runtime.store.orderedAccounts().map(\.id)
        let number = runtime.store.accountNumber(for: target.id)
        if let sample = AppResourceLocator.url(name: "coze", ext: "png", subdirectory: "platform-icons") {
            let avatar = try AvatarCodec.pngDataURL(Data(contentsOf: sample))
            try runtime.store.edit(id: target.id, name: "自定义测试账号", note: "测试备注", useProfileName: false,
                                   avatarMode: "custom", customAvatar: avatar)
            let custom = try runtime.store.get(target.id)
            try runtime.store.edit(id: target.id, name: custom.name, note: custom.note, useProfileName: false,
                                   avatarMode: "default", customAvatar: nil)
            let saved = try AccountStore(paths: paths, config: runtime.config).get(target.id)
            record("manual_name_and_avatar_modes", custom.displayName == "自定义测试账号" && custom.displayAvatar == avatar &&
                   saved.note == "测试备注" && saved.avatarMode == "default" && saved.displayAvatar.isEmpty && saved.customAvatar == avatar,
                   "processed a local image and restored the platform icon without losing manual details")
        } else {
            record("manual_name_and_avatar_modes", false, "missing packaged image")
        }
        let direction = before.first == target.id ? "down" : "up"
        try runtime.store.moveSidebarAccount(id: target.id, direction: direction, showArchived: false, selected: current)
        let saved = try AccountStore(paths: paths, config: runtime.config)
        record("sidebar_order_and_number", saved.orderedAccounts().map(\.id) != before && saved.accountNumber(for: target.id) == number,
               "display reorder saved while the fixture account number stayed stable")

        try runtime.store.toggleArchive(id: target.id)
        record("hide_preserves_live_account", (try runtime.store.get(target.id)).archived && runtime.sessionById(target.id)?.isRunning == true,
               "hiding the row left its fixture page running")

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            runtime.clearAccountData(id: target.id) { continuation.resume(with: $0) }
        }
        try runtime.removeClearedAccount(target.id)
        let after = try AccountStore(paths: paths, config: runtime.config).accounts
        record("clear_then_delete_owned_account", Set(after.map(\.id)) == Set(before.filter { $0 != target.id }) &&
               runtime.selectedAccountId == current && runtime.sessionById(target.id) == nil,
               "only the selected synthetic deletion target was removed and the current account stayed selected")
    }

    private func executable(_ args: [String]) async throws -> (Int32, [String: Any]) {
        let paths = self.paths
        guard let exe = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("zhijinhua-native-compare") else {
            throw NSError(domain: "Harness", code: 6)
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    let cli = Process()
                    cli.executableURL = exe
                    cli.arguments = args + ["--data-root", paths.root.path, "--json"]
                    let out = Pipe()
                    cli.standardOutput = out
                    try cli.run()
                    let bytes = out.fileHandleForReading.readDataToEndOfFile()
                    cli.waitUntilExit()
                    let json = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] ?? [:]
                    continuation.resume(returning: (cli.terminationStatus, json))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func exerciseCLIExecutable() async throws {
        let account = runtime.store.accounts[1]
        let switchResult = try await executable(["switch", account.displayName])
        let state = switchResult.1["result"] as? [String: Any]
        record("packaged_cli_chinese_switch",
               switchResult.0 == 0 && (state?["selected"] as? String) == account.id.uuidString,
               "real executables used the candidate socket and changed selection")
        let before = runtime.sidebarCollapsed
        let invalid = try await executable(["sidebar", "invalid"])
        record("packaged_cli_invalid_exit2",
               invalid.0 == 2 && runtime.sidebarCollapsed == before,
               "rejected invalid sidebar argument without changing sidebar")
        let collapse = try await executable(["sidebar", "collapse"])
        let collapsed = runtime.sidebarCollapsed
        let expand = try await executable(["sidebar", "expand"])
        record("packaged_cli_compact_sidebar", collapse.0 == 0 && collapsed && expand.0 == 0 && !runtime.sidebarCollapsed,
               "collapsed and expanded the real account sidebar")
    }

    private func exercisePersistence(_ accounts: [AccountRecord]) async throws {
        let file = paths.root.appendingPathComponent("qa-persistence.json")
        if restartProbe {
            let markers = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
            guard markers.count == accounts.count else { throw NSError(domain: "Harness", code: 4) }
            for account in accounts {
                let id = account.id.uuidString.lowercased()
                guard let marker = markers[id], let session = runtime.sessionById(account.id) else {
                    throw NSError(domain: "Harness", code: 5)
                }
                let storage = try await js(session, "localStorage.getItem('cold-restart-proof')") as? String
                let cookie = try await js(session, "document.cookie") as? String ?? ""
                let cookieKept = cookie.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.contains("cold_restart=\(marker)")
                record("cold_restart_\(runtime.store.accountNumber(for: account.id)!)",
                       storage == marker && cookieKept,
                       "storage restored=\(storage == marker), cookie restored=\(cookieKept)")
            }
        } else {
            var markers: [String: String] = [:]
            for account in accounts {
                let value = UUID().uuidString.lowercased()
                let session = runtime.sessionById(account.id)!
                _ = try await js(session, "localStorage.setItem('cold-restart-proof','\(value)');document.cookie='cold_restart=\(value);path=/;max-age=86400;SameSite=Lax';true")
                markers[account.id.uuidString.lowercased()] = value
            }
            // Leave the fixture running briefly after writes, like a completed login.
            // Re-read via WebKit before asking the app to quit normally.
            try await Task.sleep(nanoseconds: 2_000_000_000)
            for account in accounts {
                let session = runtime.sessionById(account.id)!
                guard try await js(session, "localStorage.getItem('cold-restart-proof')") as? String == markers[account.id.uuidString.lowercased()] else {
                    throw NSError(domain: "Harness", code: 8)
                }
            }
            try AtomicFileWriter.write(JSONEncoder().encode(markers), to: file)
            record("cold_restart_seeded", markers.count == accounts.count, "wrote and read back unique persistent values before normal exit")
        }
    }
}
