import Foundation
import CryptoKit

public struct UpdateManifest: Codable {
    public let schema: Int
    public let appId: String
    public let platform: String
    public let arch: String
    public let version: String
    public let size: Int
    public let sha256: String
    public let urls: [String]
}

public struct SignedUpdateEnvelope: Codable {
    public let payload: String
    public let signature: String
}

public enum UpdateVerifier {
    public static func loadPublicKey(bundle: Bundle? = nil) throws -> Data {
        let bundle = bundle ?? .module
        guard let url = bundle.url(forResource: "update-public-key", withExtension: "pem") else {
            throw NSError(domain: "NativeCompare", code: 30, userInfo: [NSLocalizedDescriptionKey: "缺少更新公钥"])
        }
        let pem = try String(contentsOf: url, encoding: .utf8)
        let lines = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }
        return Data(base64Encoded: lines.joined()) ?? Data()
    }

    public static func verify(envelope: SignedUpdateEnvelope, expectedAppId: String, platform: String, arch: String) throws -> UpdateManifest {
        guard let payload = Data(base64Encoded: envelope.payload),
              let signature = Data(base64Encoded: envelope.signature),
              signature.count == 64 else {
            throw NSError(domain: "NativeCompare", code: 31, userInfo: [NSLocalizedDescriptionKey: "更新说明格式无效。"])
        }
        let der = try loadPublicKey()
        guard der.count >= 32 else {
            throw NSError(domain: "NativeCompare", code: 31, userInfo: [NSLocalizedDescriptionKey: "公钥无效。"])
        }
        let raw = der.suffix(32)
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
        guard publicKey.isValidSignature(signature, for: payload) else {
            throw NSError(domain: "NativeCompare", code: 32, userInfo: [NSLocalizedDescriptionKey: "更新签名校验失败。"])
        }
        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: payload)
        guard manifest.schema == 1,
              manifest.appId == expectedAppId,
              manifest.platform == platform,
              manifest.arch == arch,
              manifest.size > 0,
              manifest.urls.allSatisfy(allowedDownload) else {
            throw NSError(domain: "NativeCompare", code: 33, userInfo: [NSLocalizedDescriptionKey: "更新说明与此应用不匹配。"])
        }
        return manifest
    }

    public static func allowedDownload(_ urlString: String) -> Bool {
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

    public static func checkFeedPublished(config: [String: Any]) -> Bool {
        config["defaultChannelPublished"] as? Bool ?? false
    }

    public static func loadUpdateConfig() -> [String: Any] {
        guard let data = BundleResources.data(named: "update-native-config", extension: "json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }
}