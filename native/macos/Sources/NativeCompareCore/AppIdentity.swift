import Foundation

public struct AppIdentity: Codable, Sendable {
    public let appId: String
    public let bundleId: String
    public let displayName: String
    public let internalName: String
    public let version: String
    public let protocolVersion: Int
    public let minimumMacOS: String
    public let dataDirName: String
    public let electronDataDirName: String
    public let candidateRootMarker: String

    public static func load(bundle: Bundle? = nil) throws -> AppIdentity {
        let bundle = bundle ?? .module
        guard let url = bundle.url(forResource: "app-identity", withExtension: "json") else {
            throw NSError(domain: "NativeCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing app-identity.json"])
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(AppIdentity.self, from: data)
    }
}

public enum NativeCompareMetadata {
    public static let ipcEndpointVersion = "native-compare-v1"
}