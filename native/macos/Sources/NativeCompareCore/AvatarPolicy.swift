import Foundation

public enum AvatarPolicy {
    public static let maxUploadBytes = 8 * 1024 * 1024
    public static let maxFetchBytes = 2 * 1024 * 1024
    public static let maxDimension = 8192

    public static func isValidDataURL(_ value: String) -> Bool {
        guard value.count <= 160_000,
              value.hasPrefix("data:image/png;base64,") else { return false }
        let b64 = String(value.dropFirst("data:image/png;base64,".count))
        return b64.range(of: #"^[A-Za-z0-9+/=]+$"#, options: .regularExpression) != nil
    }

    public static func trustedAvatarHost(_ value: String, platform: String) -> Bool {
        guard let url = URL(string: value),
              url.scheme == "https",
              url.port == nil,
              url.user == nil,
              url.password == nil,
              let host = url.host else { return false }
        let hosts = avatarHosts(platform: platform)
        return hosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") })
    }

    private static func avatarHosts(platform: String) -> [String] {
        let byteHosts = ["byteacctimg.com", "byteimg.com", "ibyteimg.com", "pstatp.com", "douyinpic.com", "bytedance.net"]
        switch platform {
        case "coze": return ["coze.cn"] + byteHosts
        case "doubao": return ["doubao.com"] + byteHosts
        case "workbuddy": return ["workbuddy.cn", "qlogo.cn", "qpic.cn", "tencent-cloud.net"]
        case "aily": return ["feishu.cn", "feishucdn.com", "larksuitecdn.com"] + byteHosts
        case "qwenwork": return ["qwenwork.cn", "alicdn.com", "dingtalk.com", "dingding.xin"]
        default: return []
        }
    }
}