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
                record("cold_restart_\(runtime.store.accountNumber(for: account.id)!)",
                       storage == marker && cookie.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.contains("cold_restart=\(marker)"),
                       "persistent cookie and storage written by previous process only")
            }
        } else {
            var markers: [String: String] = [:]
            for account in accounts {
                let value = UUID().uuidString.lowercased()
                let session = runtime.sessionById(account.id)!
                _ = try await js(session, "localStorage.setItem('cold-restart-proof','\(value)');document.cookie='cold_restart=\(value);path=/;max-age=86400;SameSite=Lax';true")
                markers[account.id.uuidString.lowercased()] = value
            }
            try AtomicFileWriter.write(JSONEncoder().encode(markers), to: file)
            record("cold_restart_seeded", markers.count == accounts.count, "seeded unique persistent values")
        }
    }
}
