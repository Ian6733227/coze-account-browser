import Foundation

public struct ControlRequest: Decodable {
    public let v: Int
    public let requestId: String
    public let command: String
    public let auth: String?
    public let account: String?
    public let url: String?
    public let collapsed: Bool?
}

public struct ControlResponse: Encodable {
    public let ok: Bool
    public let requestId: String?
    public let result: [String: AnyCodable]?
    public let error: ControlResponseError?

    public static func success(requestId: String, result: [String: AnyCodable]) -> ControlResponse {
        ControlResponse(ok: true, requestId: requestId, result: result, error: nil)
    }

    public static func failure(requestId: String?, error: ControlResponseError) -> ControlResponse {
        ControlResponse(ok: false, requestId: requestId, result: nil, error: error)
    }
}

public struct ControlResponseError: Encodable {
    public let code: String
    public let message: String
}

public struct AnyCodable: Encodable {
    private let value: Any
    public init(_ value: Any) { self.value = value }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case let v as String: try container.encode(v)
        case let v as Bool: try container.encode(v)
        case let v as Int: try container.encode(v)
        case let v as Double: try container.encode(v)
        case let v as [String: Any]: try container.encode(v.mapValues { AnyCodable($0) })
        case let v as [Any]: try container.encode(v.map { AnyCodable($0) })
        case is NSNull: try container.encodeNil()
        default:
            try container.encode(String(describing: value))
        }
    }
}

public protocol BrowserControlState: AnyObject {
    var selectedAccountId: UUID? { get }
    var sidebarCollapsed: Bool { get }
    func snapshot(version: String) -> [String: AnyCodable]
    func select(accountId: UUID)
    func openPage(accountId: UUID, url: String) -> [String: AnyCodable]
    func openAll()
    func setSidebarCollapsed(_ collapsed: Bool)
    func accountHomes() -> [String: String]
}

public final class ControlDispatcher {
    private let store: AccountStore
    private let config: SharedConfig
    private let version: String
    private weak var browser: BrowserControlState?
    public var isBusy: () -> Bool = { false }
    /// Runs browser mutations on the AppKit main thread and returns post-mutation snapshot.
    public var performOnBrowser: ((@escaping () throws -> [String: AnyCodable]) throws -> [String: AnyCodable]) = { try $0() }

    public init(store: AccountStore, config: SharedConfig, version: String, browser: BrowserControlState) {
        self.store = store
        self.config = config
        self.version = version
        self.browser = browser
    }

    public func handle(request: ControlRequest, authToken: String?, expectedToken: String?) throws -> [String: AnyCodable] {
        guard request.v == 1,
              request.requestId.range(of: #"^[a-zA-Z0-9-]{1,64}$"#, options: .regularExpression) != nil else {
            throw ControlError(code: .invalidRequest, message: "请求协议不正确。")
        }
        if let expectedToken {
            guard authToken == expectedToken else {
                throw ControlError(code: .invalidRequest, message: "控制认证失败。")
            }
        }
        let allowed = ["status", "accounts", "switch", "open", "open-all", "sidebar"]
        guard allowed.contains(request.command) else {
            throw ControlError(code: .unsupportedCommand, message: "不支持该控制命令。")
        }
        if !["status", "accounts"].contains(request.command), isBusy() {
            throw ControlError(code: .uiBusy, message: "请先保存或取消正在打开的编辑/确认窗口。")
        }
        switch request.command {
        case "accounts":
            let snap = browser?.snapshot(version: version) ?? [:]
            return ["protocolVersion": AnyCodable(1), "accounts": snap["accounts"] ?? AnyCodable([])]
        case "switch":
            guard let account = request.account else { throw ControlError(code: .invalidRequest, message: "请求协议不正确。") }
            let resolved = try resolveAccount(account)
            return try performOnBrowser {
                try self.ensureActive(resolved)
                self.browser?.select(accountId: resolved.id)
                return self.browser?.snapshot(version: self.version) ?? [:]
            }
        case "open":
            guard let url = request.url else { throw ControlError(code: .invalidRequest, message: "请求协议不正确。") }
            let resolved = try resolveAccount(request.account)
            let platform = resolved.platform ?? "coze"
            let homes = config.platforms.mapValues(\.home)
            let normalized = try URLPolicy.accountPageURL(url, platform: platform, homeByPlatform: homes)
            return try performOnBrowser {
                try self.ensureActive(resolved)
                let effect = self.browser?.openPage(accountId: resolved.id, url: normalized) ?? [:]
                var snap = self.browser?.snapshot(version: self.version) ?? [:]
                for (k, v) in effect { snap[k] = v }
                return snap
            }
        case "open-all":
            return try performOnBrowser {
                self.browser?.openAll()
                return self.browser?.snapshot(version: self.version) ?? [:]
            }
        case "sidebar":
            guard let collapsed = request.collapsed else { throw ControlError(code: .invalidRequest, message: "collapsed必须是布尔值。") }
            return try performOnBrowser {
                self.browser?.setSidebarCollapsed(collapsed)
                return self.browser?.snapshot(version: self.version) ?? [:]
            }
        default:
            return browser?.snapshot(version: version) ?? [:]
        }
    }

    private func resolveAccount(_ selector: String?) throws -> AccountRecord {
        let account = try AccountResolver.resolve(store: store, selector: selector, fallback: browser?.selectedAccountId)
        if account.archived {
            throw ControlError(code: .accountArchived, message: "该账号已停用，请先在界面中恢复。")
        }
        return account
    }

    private func ensureActive(_ account: AccountRecord) throws {
        _ = account
    }
}