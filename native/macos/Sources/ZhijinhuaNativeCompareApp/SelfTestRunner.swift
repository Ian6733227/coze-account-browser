import Foundation
import AppKit
import WebKit
import NativeCompareCore

/// Only runs in the explicitly synthetic, independently owned candidate root.
@MainActor final class SelfTestRunner {
    let runtime: AppRuntime
    let paths: DataPaths
    let manifestPath: URL
    private var results: [[String: Any]] = []
    init(runtime: AppRuntime, paths: DataPaths, manifestPath: URL) {
        self.runtime = runtime; self.paths = paths; self.manifestPath = manifestPath
    }
    func run(completion: @escaping (Int32) -> Void) {
        Task { @MainActor in
            do { try await exercise() }
            catch { record("harness_error", false, error.localizedDescription) }
            do {
                let payload: [String: Any] = ["ownedPaths": [paths.root.path, paths.controlDirectory.path],
                  "datastoreIds": runtime.store.accounts.map { $0.id.uuidString.lowercased() }, "results": results,
                  "scope": "synthetic in-process checks; full cold-restart/updater/GUI acceptance still required"]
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
        let status = try await ipc("status")
        record("cli_status", status["ok"] as? Bool == true, "live socket roundtrip")
        let bad = try await ipc("switch", ["account": "not-a-real-account-名称🙂"])
        record("cli_bad_account", bad["ok"] as? Bool == false, "negative selector")
        runtime.windowController?.setBusy(true)
        let blocked = try await ipc("switch", ["account": "1"])
        let busyStatus = try await ipc("status")
        runtime.windowController?.setBusy(false)
        record("cli_modal_block", (blocked["error"] as? [String: Any])?["code"] as? String == "UI_BUSY" && busyStatus["ok"] as? Bool == true, "mutation refused, read allowed")
        let help = AppResourceLocator.helpIndexURL()
        record("packaged_help", help.map { FileManager.default.fileExists(atPath: $0.path) } ?? false, "actual asset exists")
        // Updater is not called here: a distinct outside-helper fixture owns that acceptance.
    }
}
