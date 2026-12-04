import Foundation

public struct PlatformDef: Codable, Sendable {
    public let label: String
    public let home: String
}

public struct ThemeDef: Codable, Sendable {
    public let label: String
    public let scheme: String
    public let colors: [String: String]
}

public struct SharedConfig: Sendable {
    public let platforms: [String: PlatformDef]
    public let themes: [String: ThemeDef]
    public let profileScripts: [String: String]
    public let identity: AppIdentity

    public static func load(bundle: Bundle? = nil) throws -> SharedConfig {
        let bundle = bundle ?? .module
        let identity = try AppIdentity.load(bundle: bundle)
        let platforms = try decodeDict(PlatformDef.self, name: "platforms", bundle: bundle)
        let themes = try decodeDict(ThemeDef.self, name: "themes", bundle: bundle)
        let profileScripts = try decodeDict(String.self, name: "profile-scripts", bundle: bundle)
        return SharedConfig(platforms: platforms, themes: themes, profileScripts: profileScripts, identity: identity)
    }

    private static func decodeDict<T: Decodable>(_ type: T.Type, name: String, bundle: Bundle) throws -> [String: T] {
        guard let url = bundle.url(forResource: name, withExtension: "json") else {
            throw NSError(domain: "NativeCompare", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing \(name).json"])
        }
        return try JSONDecoder().decode([String: T].self, from: Data(contentsOf: url))
    }

    public func knownPlatform(_ id: String?) -> Bool {
        guard let id else { return false }
        return platforms[id] != nil
    }

    public func knownTheme(_ id: String?) -> Bool {
        guard let id else { return false }
        return themes[id] != nil
    }

    public func matchesPlatform(account: AccountRecord, view: String) -> Bool {
        view == "all" || (account.platform ?? "coze") == view
    }
}