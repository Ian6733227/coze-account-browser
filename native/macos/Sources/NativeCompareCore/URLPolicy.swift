import Foundation

public enum URLPolicyError: Error {
    case invalidURL(String)
}

public enum URLPolicy {
    private static let cozeHosts: Set<String> = ["coze.cn", "www.coze.cn", "space.coze.cn"]

    public static func accountPageURL(_ value: String, platform: String, homeByPlatform: [String: String]) throws -> String {
        if platform == "coze" { return try pageURL(value) }
        guard let home = homeByPlatform[platform], value.count <= 4096 else {
            throw URLPolicyError.invalidURL("请使用该平台登记的首页链接。")
        }
        guard let homeURL = URL(string: home), let url = URL(string: value) else {
            throw URLPolicyError.invalidURL("链接格式不正确。")
        }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let homePath = homeURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normPath = path.isEmpty ? "/" : "/\(path)"
        let normHome = homePath.isEmpty ? "/" : "/\(homePath)"
        guard url.scheme == homeURL.scheme,
              url.host == homeURL.host,
              url.user == nil, url.password == nil, url.port == homeURL.port,
              url.query == nil, url.fragment == nil,
              normPath == normHome else {
            throw URLPolicyError.invalidURL("请使用该平台登记的首页链接。")
        }
        return url.absoluteString
    }

    public static func pageURL(_ value: String) throws -> String {
        guard value.count <= 4096 else { throw URLPolicyError.invalidURL("请提供扣子的HTTPS页面链接。") }
        guard let url = URL(string: value), url.scheme == "https",
              let host = url.host, cozeHosts.contains(host),
              url.port == nil, url.user == nil, url.password == nil else {
            throw URLPolicyError.invalidURL("仅支持扣子官网的HTTPS页面链接。")
        }
        if (URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath.lowercased() ?? "").range(of: "%2f|%5c", options: .regularExpression) != nil {
            throw URLPolicyError.invalidURL("请使用不含编码路径分隔符的页面链接。")
        }
        let route = url.path.isEmpty ? "/" : url.path
        if route != "/" {
            let pattern = #"^/(session|project|space|task|chat|workspaces|agent|agents|store|overview|home)(/|$)"#
            guard route.range(of: pattern, options: .regularExpression) != nil else {
                throw URLPolicyError.invalidURL("仅支持扣子首页、会话、项目等网页路径。")
            }
        }
        if let query = url.query {
            for key in query.split(separator: "&").compactMap({ $0.split(separator: "=").first }) {
                let lower = String(key).removingPercentEncoding?.lowercased() ?? key.lowercased()
                if lower.contains("token") || lower.contains("password") || lower.contains("secret") ||
                    lower.contains("authorization") || lower.contains("api") && lower.contains("key") || lower == "code" {
                    throw URLPolicyError.invalidURL("请使用不含认证参数的页面链接。")
                }
            }
        }
        return url.absoluteString
    }

    public static func safeResumeURL(_ value: String, platform: String, homeByPlatform: [String: String] = [:]) -> String? {
        do {
            let full = try accountPageURL(value, platform: platform, homeByPlatform: homeByPlatform)
            guard let url = URL(string: full) else { return nil }
            return url.origin + url.path
        } catch {
            return nil
        }
    }

    public static func safeResumeURL(_ value: String, platform: String) -> String? {
        let homes = SharedConfigLoader.cachedHomes()
        return safeResumeURL(value, platform: platform, homeByPlatform: homes)
    }

    public static func denyNavigation(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return true }
        if ["javascript", "file", "data", "blob", "about"].contains(scheme) { return true }
        if scheme != "http" && scheme != "https" { return true }
        return false
    }
}

public enum SharedConfigLoader {
    private static var homes: [String: String]?
    public static func cachedHomes() -> [String: String] {
        if let homes { return homes }
        let map = (try? SharedConfig.load())?.platforms.mapValues(\.home) ?? [:]
        homes = map
        return map
    }
}

private extension URL {
    var origin: String {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = port
        return components.string ?? "\(scheme ?? "")://\(host ?? "")"
    }
}