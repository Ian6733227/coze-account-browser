import Foundation
import CryptoKit

public struct UpdateManifest: Codable, Sendable {
    public let schema: Int
    public let appId: String
    public let platform: String
    public let arch: String
    public let version: String
    public let size: Int
    public let sha256: String
    public let urls: [String]
    public init(schema: Int, appId: String, platform: String, arch: String, version: String, size: Int, sha256: String, urls: [String]) {
        self.schema = schema; self.appId = appId; self.platform = platform; self.arch = arch
        self.version = version; self.size = size; self.sha256 = sha256; self.urls = urls
    }
}

public struct SignedUpdateEnvelope: Codable, Equatable, Sendable {
    public let payload: String
    public let signature: String
    public init(payload: String, signature: String) { self.payload = payload; self.signature = signature }
}

public enum UpdateTrustAnchor: Sendable {
    case production
    /// Unit/QA only — never from downloaded manifest.
    case qaEphemeral(publicKeyDER: Data)
}

public enum UpdateError: Error, LocalizedError {
    case invalidFormat(String)
    case signatureFailed
    case manifestRejected(String)
    case downloadRejected(String)
    case shutdownMismatch(String)

    public var errorDescription: String? {
        switch self {
        case .invalidFormat(let m), .manifestRejected(let m), .downloadRejected(let m), .shutdownMismatch(let m): return m
        case .signatureFailed: return "更新签名校验失败。"
        }
    }
}

public enum UpdateVerifier {
    public static func loadPublicKeyDER(bundle: Bundle? = nil) throws -> Data {
        let bundle = bundle ?? .module
        guard let url = bundle.url(forResource: "update-public-key", withExtension: "pem") else {
            throw UpdateError.invalidFormat("缺少更新公钥")
        }
        let pem = try String(contentsOf: url, encoding: .utf8)
        let lines = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }
        guard let der = Data(base64Encoded: lines.joined()), der.count >= 32 else {
            throw UpdateError.invalidFormat("公钥 PEM 无效")
        }
        return der
    }

    public static func verify(
        envelope: SignedUpdateEnvelope,
        expectedAppId: String,
        platform: String = "darwin",
        arch: String = "arm64",
        trustAnchor: UpdateTrustAnchor = .production
    ) throws -> UpdateManifest {
        guard let payload = Data(base64Encoded: envelope.payload),
              let signature = Data(base64Encoded: envelope.signature),
              signature.count == 64 else {
            throw UpdateError.invalidFormat("更新说明格式无效。")
        }
        let der: Data
        switch trustAnchor {
        case .production:
            der = try loadPublicKeyDER()
        case .qaEphemeral(let key):
            der = key
        }
        guard der.count == 44, der.prefix(12) == Data([0x30,0x2a,0x30,0x05,0x06,0x03,0x2b,0x65,0x70,0x03,0x21,0x00]) else { throw UpdateError.invalidFormat("公钥无效。") }
        let raw = der.suffix(32)
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
        guard publicKey.isValidSignature(signature, for: payload) else {
            throw UpdateError.signatureFailed
        }
        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: payload)
        try validateManifest(manifest, expectedAppId: expectedAppId, platform: platform, arch: arch, trustAnchor: trustAnchor)
        return manifest
    }

    public static func validateManifest(
        _ manifest: UpdateManifest,
        expectedAppId: String,
        platform: String,
        arch: String,
        trustAnchor: UpdateTrustAnchor
    ) throws {
        guard manifest.schema == 1 else { throw UpdateError.manifestRejected("schema") }
        guard manifest.appId == expectedAppId else { throw UpdateError.manifestRejected("appId") }
        guard manifest.platform == platform, manifest.arch == arch else { throw UpdateError.manifestRejected("platform/arch") }
        guard isNumericSemVer(manifest.version) else { throw UpdateError.manifestRejected("version") }
        guard manifest.size > 0, manifest.size <= 512 * 1024 * 1024 else { throw UpdateError.manifestRejected("size") }
        guard isSHA256Hex(manifest.sha256) else { throw UpdateError.manifestRejected("sha256") }
        guard !manifest.urls.isEmpty else { throw UpdateError.manifestRejected("urls") }
        if case .production = trustAnchor {
            guard manifest.urls.allSatisfy(allowedProductionDownload) else {
                throw UpdateError.manifestRejected("url not approved")
            }
        }
    }

    public static func allowedProductionDownload(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString),
              url.scheme == "https",
              url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil else { return false }
        if url.host == "github.com" {
            return url.path.hasPrefix("/Ian6733227/coze-account-browser/releases/download/")
        }
        if url.host == "soft.jiunai.tech" {
            return url.path.range(of: #"^/download/zhijinhua-native-compare-\d+$"#, options: .regularExpression) != nil
        }
        return false
    }

    /// Runtime feed path: loopback and arbitrary hosts are never allowed.
    public static func allowsRuntimeDownloadURL(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString) else { return false }
        if url.host == "127.0.0.1" || url.host == "localhost" { return false }
        return allowedProductionDownload(urlString)
    }

    static func isSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }
    }

    static func isNumericSemVer(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(parts.count) else { return false }
        return parts.allSatisfy { part in !part.isEmpty && part.utf8.allSatisfy { (48...57).contains($0) } }
    }

    public static func validateNumericSemVer(_ value: String) -> Bool {
        isNumericSemVer(value)
    }

    public static func checkFeedPublished(config: [String: Any]) -> Bool {
        config["defaultChannelPublished"] as? Bool ?? false
    }

    public static func loadUpdateConfig() -> [String: Any] {
        guard let data = BundleResources.data(named: "update-native-config", extension: "json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }
}

/// QA-only loopback contract read from an owned harness marker; not used by production runtime download API.
public struct UpdateQADownloadContract: Sendable {
    public let allowedOrigin: URL

    public init?(markerURL: URL) {
        guard let data = try? Data(contentsOf: markerURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let origin = json["allowedOrigin"] as? String,
              let url = URL(string: origin),
              let host = url.host, (host == "127.0.0.1" || host == "localhost"),
              url.scheme == "http",
              let port = url.port, (1024...65535).contains(port) else { return nil }
        self.allowedOrigin = url
    }

    public func allows(_ downloadURL: String) -> Bool {
        guard let url = URL(string: downloadURL), url.scheme == "http" else { return false }
        return url.host == allowedOrigin.host && url.port == allowedOrigin.port
    }
}
