import Foundation

public enum UpdateCheckSource: String, Codable, CaseIterable, Sendable {
    case auto
    case server
    case github
}

public struct UpdatePreferences: Codable, Equatable, Sendable {
    public var source: UpdateCheckSource
    public var automatic: Bool

    public init(source: UpdateCheckSource = .auto, automatic: Bool = true) {
        self.source = source
        self.automatic = automatic
    }
}

public struct NativeUpdateFeed: Sendable {
    public let feedName: String
    public let serverFeed: URL
}

public struct UpdateCheckOutcome: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case channelUnpublished
        case current
        case available(version: String, resolvedSource: UpdateCheckSource)
        case error(message: String)
    }

    public let phase: Phase
    public let envelope: SignedUpdateEnvelope?
    public init(phase: Phase, envelope: SignedUpdateEnvelope? = nil) {
        self.phase = phase
        self.envelope = envelope
    }
}

/// In-process CI/test hook only — production GUI never supplies a custom transport.
public protocol UpdateManifestTransport: Sendable {
    func fetch(from url: URL) throws -> Data
}

public enum NativeUpdateClient {
    public static let maxManifestBytes = 65_536
    public static let fetchTimeout: TimeInterval = 10
    public static let maxRedirects = 5
    private static let githubReleases = URL(string: "https://github.com/Ian6733227/coze-account-browser/releases/latest/download/")!

    public static var updatePreferencesFileName: String { "update-preferences.json" }

    public static func loadPreferences(paths: DataPaths) -> UpdatePreferences {
        let url = paths.root.appendingPathComponent(updatePreferencesFileName)
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(StoredPreferences.self, from: data) else {
            return UpdatePreferences()
        }
        let source = UpdateCheckSource(rawValue: stored.source ?? "") ?? .auto
        guard UpdateCheckSource.allCases.contains(source) else { return UpdatePreferences() }
        return UpdatePreferences(source: source, automatic: stored.automatic ?? true)
    }

    private struct StoredPreferences: Codable {
        var source: String?
        var automatic: Bool?
    }

    public static func savePreferences(_ prefs: UpdatePreferences, paths: DataPaths) throws {
        guard UpdateCheckSource.allCases.contains(prefs.source) else {
            throw UpdateError.invalidFormat("更新设置无效。")
        }
        let payload: [String: Any] = ["source": prefs.source.rawValue, "automatic": prefs.automatic]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) + Data("\n".utf8)
        try AtomicFileWriter.write(data, to: paths.root.appendingPathComponent(updatePreferencesFileName))
    }

    public static func feedConfig(platform: String, arch: String) throws -> NativeUpdateFeed {
        let config = UpdateVerifier.loadUpdateConfig()
        let feeds = config["feeds"] as? [String: [String: String]] ?? [:]
        let key = platform == "darwin" ? "macos-\(arch)" : "windows-\(arch)"
        guard let entry = feeds[key],
              let name = entry["feedName"],
              let feed = entry["serverFeed"],
              let server = URL(string: feed),
              server.scheme == "https",
              server.absoluteString == "https://soft.jiunai.tech/updates/zhijinhua-native-compare/\(key).json",
              name == "update-native-\(key).json" else {
            throw UpdateError.invalidFormat("原生更新通道配置无效。")
        }
        return NativeUpdateFeed(feedName: name, serverFeed: server)
    }

    public static func check(
        identity: AppIdentity,
        preferences: UpdatePreferences,
        platform: String = "darwin",
        arch: String = "arm64",
        transport: UpdateManifestTransport? = nil,
        trustAnchor: UpdateTrustAnchor = .production
    ) async -> UpdateCheckOutcome {
        let config = UpdateVerifier.loadUpdateConfig()
        if transport == nil, !UpdateVerifier.checkFeedPublished(config: config) {
            return UpdateCheckOutcome(phase: .channelUnpublished)
        }
        do {
            let feed = try feedConfig(platform: platform, arch: arch)
            let order: [UpdateCheckSource] = preferences.source == .auto ? [.server, .github] : [preferences.source]
            var lastError: String?
            for source in order {
                do {
                    let envelope = try await fetchEnvelope(
                        source: source,
                        feed: feed,
                        transport: transport
                    )
                    let manifest = try UpdateVerifier.verify(
                        envelope: envelope,
                        expectedAppId: identity.appId,
                        platform: platform,
                        arch: arch,
                        trustAnchor: trustAnchor
                    )
                    try UpdateVerifier.validateManifest(manifest, expectedAppId: identity.appId,
                                                        platform: platform, arch: arch, trustAnchor: .production)
                    if UpdateVersionOrdering.isNewer(manifest.version, than: identity.version) {
                        return UpdateCheckOutcome(phase: .available(version: manifest.version, resolvedSource: source), envelope: envelope)
                    }
                    return UpdateCheckOutcome(phase: .current)
                } catch let error as UpdateError {
                    lastError = error.localizedDescription
                } catch {
                    lastError = (error as NSError).localizedDescription
                }
                if preferences.source != .auto { break }
            }
            if let lastError { return UpdateCheckOutcome(phase: .error(message: lastError)) }
            return UpdateCheckOutcome(phase: .error(message: "暂时无法检查更新，请稍后重试。"))
        } catch {
            return UpdateCheckOutcome(phase: .error(message: error.localizedDescription))
        }
    }

    private static func fetchEnvelope(
        source: UpdateCheckSource,
        feed: NativeUpdateFeed,
        transport: UpdateManifestTransport?
    ) async throws -> SignedUpdateEnvelope {
        switch source {
        case .server:
            let data = try await fetchJSON(from: feed.serverFeed, transport: transport, allowed: { $0 == feed.serverFeed })
            return try decodeEnvelope(data)
        case .github:
            let initial = githubReleases.appendingPathComponent(feed.feedName)
            let data = try await fetchJSON(from: initial, transport: transport) { url in
                guard url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
                      url.fragment == nil else { return false }
                if url == initial { return true }
                if ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host ?? "") {
                    return true
                }
                return url.host == "github.com" && url.query == nil &&
                    url.path.hasPrefix("/Ian6733227/coze-account-browser/releases/download/") &&
                    url.lastPathComponent == feed.feedName
            }
            return try decodeEnvelope(data)
        case .auto:
            throw UpdateError.invalidFormat("更新来源无效。")
        }
    }

    private static func decodeEnvelope(_ data: Data) throws -> SignedUpdateEnvelope {
        let decoder = JSONDecoder()
        return try decoder.decode(SignedUpdateEnvelope.self, from: data)
    }

    private static func fetchJSON(
        from url: URL,
        transport: UpdateManifestTransport?,
        allowed: @escaping @Sendable (URL) -> Bool
    ) async throws -> Data {
        if let transport {
            guard allowed(url) else { throw UpdateError.downloadRejected("请求地址未获准") }
            let data = try transport.fetch(from: url)
            guard data.count <= maxManifestBytes else { throw UpdateError.invalidFormat("更新说明过大。") }
            return data
        }
        return try await ProductionManifestFetcher.fetch(url: url, allowed: allowed)
    }
}

public enum UpdateVersionOrdering {
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard UpdateVerifier.validateNumericSemVer(candidate),
              UpdateVerifier.validateNumericSemVer(current) else { return false }
        let lhs = candidate.split(separator: ".")
        let rhs = current.split(separator: ".")
        let a = lhs.compactMap { Int($0) }
        let b = rhs.compactMap { Int($0) }
        guard a.count == lhs.count, b.count == rhs.count else { return false }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let left = i < a.count ? a[i] : 0
            let right = i < b.count ? b[i] : 0
            if left != right { return left > right }
        }
        return false
    }
}

private final class ProductionManifestFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let allowed: @Sendable (URL) -> Bool
    private var redirects = 0
    private var buffer = Data()
    private var continuation: CheckedContinuation<Data, Error>?

    private init(allowed: @escaping @Sendable (URL) -> Bool) {
        self.allowed = allowed
    }

    static func fetch(url: URL, allowed: @escaping @Sendable (URL) -> Bool) async throws -> Data {
        guard allowed(url) else { throw UpdateError.downloadRejected("请求地址未获准") }
        let fetcher = ProductionManifestFetcher(allowed: allowed)
        return try await withCheckedThrowingContinuation { continuation in
            fetcher.continuation = continuation
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.timeoutIntervalForRequest = NativeUpdateClient.fetchTimeout
            config.timeoutIntervalForResource = NativeUpdateClient.fetchTimeout
            let session = URLSession(configuration: config, delegate: fetcher, delegateQueue: nil)
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            session.dataTask(with: request).resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        redirects += 1
        guard redirects <= NativeUpdateClient.maxRedirects, let url = request.url, allowed(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= NativeUpdateClient.maxManifestBytes - buffer.count else {
            dataTask.cancel()
            finish(UpdateError.invalidFormat("更新说明过大。"))
            return
        }
        buffer.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        if let error {
            finish(error)
            return
        }
        guard let http = task.response as? HTTPURLResponse, let url = http.url, allowed(url),
              (200...299).contains(http.statusCode) else {
            finish(UpdateError.downloadRejected("更新服务暂不可用。"))
            return
        }
        if let length = http.value(forHTTPHeaderField: "Content-Length"),
           let value = Int(length), value > NativeUpdateClient.maxManifestBytes {
            finish(UpdateError.invalidFormat("更新说明过大。"))
            return
        }
        guard buffer.count <= NativeUpdateClient.maxManifestBytes else {
            finish(UpdateError.invalidFormat("更新说明过大。"))
            return
        }
        continuation?.resume(returning: buffer)
        continuation = nil
    }

    private func finish(_ error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
