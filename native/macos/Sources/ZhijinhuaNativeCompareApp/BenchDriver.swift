import Foundation
import AppKit
import WebKit
import NativeCompareCore

/// QA-only memory bench driver — JSONL contract in native/docs/BENCH-DRIVER-R9.md
@MainActor final class BenchDriver {
    private let runtime: AppRuntime
    private let output: URL
    private let accountCount: Int
    private let fixtureBase: URL
    private let startedMono: Double

    private static let sampleSeconds = 30
    nonisolated private static let benchToken = "native-compare-bench-v1"

    init(runtime: AppRuntime, output: URL, accountCount: Int, fixtureBase: URL) throws {
        self.runtime = runtime
        self.output = output
        self.accountCount = accountCount
        self.fixtureBase = fixtureBase
        self.startedMono = Self.monotonicMs()
        try Self.validateOwnedBenchRoot(runtime.paths.root)
    }

    nonisolated static func validateLaunchEnvironment(bundleId: String, identity: AppIdentity, dataRoot: URL?) throws -> BenchLaunch {
        let args = CommandLine.arguments
        guard args.contains(where: { $0.hasPrefix("--bench-") }) else { return BenchLaunch(mode: false, malformed: false, url: nil, accounts: 0, output: nil) }
        let invalid = BenchLaunch(mode: false, malformed: true, url: nil, accounts: 0, output: nil)
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count, !args[i + 1].hasPrefix("--") else { return nil }
            return args[i + 1]
        }
        guard args.contains("--bench-mode"),
              !args.contains("--self-test"), !args.contains("--update-helper"),
              ProcessInfo.processInfo.environment["NATIVE_BENCH_TOKEN"] == benchToken,
              let root = dataRoot, let raw = value("--bench-url"), let fixture = URL(string: raw),
              fixture.scheme == "http", fixture.host == "127.0.0.1", let port = fixture.port, port >= 1024,
              fixture.user == nil, fixture.password == nil, fixture.query == nil, fixture.fragment == nil,
              ["", "/"].contains(fixture.path), let countText = value("--bench-accounts"), let count = Int(countText),
              [0, 1, 5, 10].contains(count), bundleId.hasPrefix(identity.bundleId + ".qa."),
              let out = value("--bench-output") else { return invalid }
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let output = URL(fileURLWithPath: out).standardizedFileURL
        guard output.deletingLastPathComponent().path == resolvedRoot.path,
              output.lastPathComponent.range(of: #"^native-(cold|warm)-c[0-9]+-r[0-9]+\.jsonl$"#, options: .regularExpression) != nil,
              !FileManager.default.fileExists(atPath: output.path) else { return invalid }
        try validateOwnedBenchRoot(resolvedRoot)
        return BenchLaunch(mode: true, malformed: false, url: fixture, accounts: count, output: output)
    }

    nonisolated static func validateOwnedBenchRoot(_ root: URL) throws {
        let fm = FileManager.default
        func owned(_ file: URL, type: FileAttributeType) throws -> Bool {
            let attrs = try fm.attributesOfItem(atPath: file.path)
            return attrs[.type] as? FileAttributeType == type && (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
        }
        let marker = root.appendingPathComponent("OWNED.marker")
        let input = root.appendingPathComponent("ownership-manifest.json")
        guard try owned(root, type: .typeDirectory),
              try owned(marker, type: .typeRegular), try owned(input, type: .typeRegular),
              try owned(root.appendingPathComponent("bench.marker"), type: .typeRegular),
              try String(contentsOf: marker, encoding: .utf8) == "native-comparison-owned\n",
              let info = try JSONSerialization.jsonObject(with: Data(contentsOf: input)) as? [String: Any],
              info["kind"] as? String == "bench-data",
              info["dataRoot"] as? String == root.path, info["runRoot"] as? String == root.deletingLastPathComponent().path else {
            throw NSError(domain: "Bench", code: 2, userInfo: [NSLocalizedDescriptionKey: "基准资料目录归属不匹配"])
        }
    }

    static func seedAccounts(store: AccountStore, wanted: Int) throws {
        if wanted == 0 {
            for account in store.accounts where !account.archived {
                try store.toggleArchive(id: account.id)
            }
            return
        }
        while store.orderedAccounts().filter({ !$0.archived }).count < wanted {
            _ = try store.add(name: "扣子账号 \(store.accounts.count + 1)")
        }
        let open = store.orderedAccounts().filter { !$0.archived }
        if open.count > wanted {
            for extra in open.dropFirst(wanted) {
                try store.toggleArchive(id: extra.id)
            }
        }
    }

    func run(completion: @escaping (Int32) -> Void) {
        Task { @MainActor in
            do {
                try await exercise()
                append(["type": "bench_done", "ts": Int(Date().timeIntervalSince1970 * 1000), "exit": "normal"])
                completion(0)
            } catch {
                append(["type": "bench_error", "ts": Int(Date().timeIntervalSince1970 * 1000), "error": error.localizedDescription])
                completion(1)
            }
        }
    }

    private func exercise() async throws {
        let accounts = runtime.store.orderedAccounts().filter { !$0.archived && !runtime.store.isPaused($0.id) }
        guard accounts.count == accountCount else {
            throw NSError(domain: "Bench", code: 10, userInfo: [NSLocalizedDescriptionKey: "账号数量 \(accounts.count) != \(accountCount)"])
        }
        let probeReload = "({stored:localStorage.getItem('bench-account'),cookie:document.cookie,account:window.__benchReady?.account,rows:document.querySelectorAll('#list>.row').length,width:innerWidth,height:innerHeight})"
        let probeLive = "({tick:window.__benchReady?.tick||0,bg:window.__benchReady?.bg||0,visibility:window.__benchReady?.visibility||document.visibilityState})"

        var firstReadyMono: Double?
        let probes = accounts.map { account in Task { @MainActor in
            let id = account.id.uuidString.lowercased()
            let session = runtime.sessionById(account.id)!
            let expected = benchHomeHref(accountId: id)
            try await waitLoaded(session: session, expected: expected, timeout: 60)
            let probe = try await js(session, probeReload) as? [String: Any] ?? [:]
            let stored = probe["stored"] as? String
            let cookieStr = probe["cookie"] as? String ?? ""
            guard stored == id, probe["account"] as? String == id, probe["rows"] as? Int == 400,
                  cookieStr.split(separator: ";").contains(where: { $0.trimmingCharacters(in: .whitespaces) == "bench_account=\(id)" }) else {
                throw NSError(domain: "Bench", code: 11, userInfo: [NSLocalizedDescriptionKey: "账号 \(id) DOM/存储探针失败"])
            }
            let live = try await js(session, probeLive) as? [String: Any] ?? [:]
            if firstReadyMono == nil {
                firstReadyMono = monotonicMs()
                append(["type": "bench_first_ready", "ts": Int(Date().timeIntervalSince1970 * 1000)])
            }
            return [
                "id": id,
                "stored": id,
                "cookie": cookieStr,
                "viewport": ["width": probe["width"] ?? NSNull(), "height": probe["height"] ?? NSNull()],
                "tick": live["tick"] as? Int ?? 0,
                "bg": live["bg"] as? Int ?? 0,
                "visibility": live["visibility"] as? String ?? "unknown",
                "ready": true,
                "attributed_pids": [["pid": ProcessInfo.processInfo.processIdentifier, "kind": "main"]],
                "metrics_note": "WebKit PIDs are not attributed to main; see unattributed_webkit in samples",
            ] as [String: Any]
        } }
        var readyAccounts: [[String: Any]] = []
        for probe in probes { readyAccounts.append(try await probe.value) }
        let allReadyMono = monotonicMs()
        append([
            "type": "bench_ready",
            "ts": Int(Date().timeIntervalSince1970 * 1000),
            "started_to_ready_ms": allReadyMono - startedMono,
            "first_ready_ms": firstReadyMono.map { ($0 - startedMono) as Any } ?? NSNull(),
            "parent_timing_note": "harness measures spawn-to-ready separately via native-runner",
            "accounts": readyAccounts,
            "background_policy": "documented_in_app",
        ])

        for sec in 1...Self.sampleSeconds {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            var pageTelemetry: [[String: Any]] = []
            for account in accounts {
                let session = runtime.sessionById(account.id)!
                let live = try await js(session, probeLive) as? [String: Any] ?? [:]
                pageTelemetry.append([
                    "id": account.id.uuidString.lowercased(),
                    "tick": live["tick"] as? Int ?? 0,
                    "bg": live["bg"] as? Int ?? 0,
                    "visibility": live["visibility"] as? String ?? "unknown",
                ])
            }
            append([
                "type": "bench_sample",
                "ts": Int(Date().timeIntervalSince1970 * 1000),
                "second": sec,
                "page": pageTelemetry,
                "attributed": [["pid": ProcessInfo.processInfo.processIdentifier, "kind": "main"]],
                "unattributed_webkit": ["reason": "WebKit process attribution not available in public WKWebView API"],
            ])
        }
    }

    private func benchHomeHref(accountId: String) -> String {
        var comp = URLComponents(url: fixtureBase, resolvingAgainstBaseURL: false)!
        let basePath = comp.path.hasSuffix("/") ? comp.path : comp.path + "/"
        comp.path = basePath + "bench/home"
        comp.queryItems = [URLQueryItem(name: "account", value: accountId)]
        return comp.url!.absoluteString
    }

    private func waitLoaded(session: AccountSession, expected: String, timeout: TimeInterval) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let web = session.currentWebView(), !web.isLoading, web.url?.absoluteString == expected {
                return
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw NSError(domain: "Bench", code: 12, userInfo: [NSLocalizedDescriptionKey: "超时未加载 \(expected)"])
    }

    private func js(_ session: AccountSession, _ script: String) async throws -> Any? {
        guard let web = session.currentWebView() else { throw NSError(domain: "Bench", code: 13) }
        return try await withCheckedThrowingContinuation { cont in
            web.evaluateJavaScript(script) { value, error in
                if let error { cont.resume(throwing: error) }
                else { cont.resume(returning: value) }
            }
        }
    }

    private func append(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let line = String(data: data, encoding: .utf8) else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: output.path) {
            fm.createFile(atPath: output.path, contents: Data((line + "\n").utf8))
            return
        }
        if let handle = try? FileHandle(forWritingTo: output) {
            defer { try? handle.close() }
            try? handle.seekToEnd()
            handle.write(Data((line + "\n").utf8))
        }
    }

    private func monotonicMs() -> Double { Self.monotonicMs() }

    private static func monotonicMs() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000
    }

}

struct BenchLaunch {
    let mode: Bool
    let malformed: Bool
    let url: URL?
    let accounts: Int
    let output: URL?
}