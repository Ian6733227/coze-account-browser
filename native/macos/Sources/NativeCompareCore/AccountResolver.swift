import Foundation

public enum ControlErrorCode: String {
    case invalidRequest = "INVALID_REQUEST"
    case unsupportedCommand = "UNSUPPORTED_COMMAND"
    case invalidURL = "INVALID_URL"
    case invalidAccount = "INVALID_ACCOUNT"
    case ambiguousAccount = "AMBIGUOUS_ACCOUNT"
    case accountNotFound = "ACCOUNT_NOT_FOUND"
    case accountArchived = "ACCOUNT_ARCHIVED"
    case uiBusy = "UI_BUSY"
    case versionMismatch = "VERSION_MISMATCH"
}

public struct ControlError: Error {
    public let code: ControlErrorCode
    public let message: String
    public init(code: ControlErrorCode, message: String) { self.code = code; self.message = message }
}

public enum AccountResolver {
    public static func resolve(store: AccountStore, selector: String?, fallback: UUID?) throws -> AccountRecord {
        var raw = selector?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty, let fallback {
            return try store.get(fallback)
        }
        guard !raw.isEmpty, raw.count <= 80 else {
            throw ControlError(code: .invalidAccount, message: "请使用账号编号、固定ID或名称。")
        }
        if raw.range(of: #"^[1-9]\d*$"#, options: .regularExpression) != nil, let number = Int(raw), number >= 1, number <= store.accounts.count {
            return store.accounts[number - 1]
        }
        if let uuid = UUID(uuidString: raw), let found = store.accounts.first(where: { $0.id == uuid }) {
            return found
        }
        let byName = store.accounts.filter { $0.name == raw || ($0.useProfileName && $0.profile.name == raw) }
        if byName.count > 1 {
            throw ControlError(code: .ambiguousAccount, message: "有多个同名账号，请使用编号或固定ID。")
        }
        if let account = byName.first {
            return account
        }
        throw ControlError(code: .accountNotFound, message: "没有找到该账号。")
    }
}