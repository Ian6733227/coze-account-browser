import Foundation

public enum StoreError: Error, LocalizedError {
    case invalidFormat
    case invalidAccount
    case notFound

    public var errorDescription: String? {
        switch self {
        case .invalidFormat: return "账号记录格式异常，原文件已保留。"
        case .invalidAccount: return "账号记录包含无效名称或重复 ID。"
        case .notFound: return "没有找到这个账号，请刷新列表。"
        }
    }
}

public final class AccountStore: @unchecked Sendable {
    private let paths: DataPaths
    private let config: SharedConfig
    private let queue = DispatchQueue(label: "native-compare.store")
    private var committedAccounts: [AccountRecord]?
    private var committedUI: UIState?
    public private(set) var accounts: [AccountRecord]
    public private(set) var ui: UIState

    public init(paths: DataPaths, config: SharedConfig) throws {
        self.paths = paths
        self.config = config
        self.ui = UIState()
        try paths.ensureRoot()
        if FileManager.default.fileExists(atPath: paths.accountsFile.path) {
            let data = try Data(contentsOf: paths.accountsFile)
            accounts = try Self.validateAccounts(JSONDecoder().decode([AccountRecord].self, from: data))
        } else {
            accounts = (1...5).map { i in
                AccountRecord(
                    id: UUID(),
                    platform: nil,
                    name: "扣子账号 \(i)",
                    note: "",
                    archived: false,
                    useProfileName: true,
                    avatarMode: "sync",
                    customAvatar: "",
                    profile: ProfileSnapshot()
                )
            }
            try persistAccounts()
        }
        if FileManager.default.fileExists(atPath: paths.uiStateFile.path) {
            let uiData = try Data(contentsOf: paths.uiStateFile)
            let parsed = try JSONDecoder().decode(UIState.self, from: uiData)
            ui = Self.normalizeUI(parsed, accounts: accounts, config: config)
        } else { ui = UIState() }
        committedAccounts = accounts
        committedUI = ui
    }

    public func orderedAccounts() -> [AccountRecord] {
        let map = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        var order = ui.sidebarOrder.filter { map[$0] != nil }
        for account in accounts where !order.contains(account.id) {
            order.append(account.id)
        }
        return order.compactMap { map[$0] }
    }

    public func accountNumber(for id: UUID) -> Int? {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return nil }
        return index + 1
    }

    public func get(_ id: UUID) throws -> AccountRecord {
        guard let account = accounts.first(where: { $0.id == id }) else { throw StoreError.notFound }
        return account
    }

    public func add(name: String, note: String = "", useProfileName: Bool = true, platform: String = "coze") throws -> AccountRecord {
        guard config.knownPlatform(platform) else { throw StoreError.invalidAccount }
        var record = AccountRecord(
            id: UUID(),
            platform: platform == "coze" ? nil : platform,
            profileNamePreference: true,
            name: name,
            note: String(note.prefix(300)),
            archived: false,
            useProfileName: useProfileName,
            avatarMode: "sync",
            customAvatar: "",
            profile: ProfileSnapshot()
        )
        if platform != "coze" {
            record.platform = platform
        }
        accounts.append(record)
        try persistAccounts()
        return record
    }

    public func edit(
        id: UUID,
        name: String,
        note: String,
        useProfileName: Bool,
        avatarMode: String?,
        customAvatar: String?
    ) throws {
        _ = try get(id)
        accounts = try Self.validateAccounts(accounts.map { account in
            guard account.id == id else { return account }
            var updated = account
            updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.note = String(note.prefix(300))
            updated.useProfileName = useProfileName
            if let avatarMode, ["sync", "custom", "default"].contains(avatarMode) {
                updated.avatarMode = avatarMode
                if avatarMode == "custom", let customAvatar, AvatarPolicy.isValidDataURL(customAvatar) {
                    updated.customAvatar = customAvatar
                }
            }
            return updated
        })
        try persistAccounts()
    }

    public func profile(id: UUID, name: String, avatar: String) throws {
        _ = try get(id)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80 else { throw StoreError.invalidAccount }
        accounts = accounts.map { account in
            guard account.id == id else { return account }
            var copy = account
            copy.profile = ProfileSnapshot(
                name: trimmed,
                avatar: AvatarPolicy.isValidDataURL(avatar) ? avatar : "",
                syncedAt: Date().timeIntervalSince1970 * 1000
            )
            return copy
        }
        try persistAccounts()
    }

    public func toggleArchive(id: UUID) throws {
        _ = try get(id)
        accounts = accounts.map { account in
            guard account.id == id else { return account }
            var copy = account
            copy.archived = !account.archived
            return copy
        }
        try persistAccounts()
    }

    public func remove(id: UUID) throws {
        _ = try get(id)
        accounts = accounts.filter { $0.id != id }
        ui.sidebarOrder.removeAll { $0 == id }
        if ui.resume?.accountId == id { ui.resume = nil }
        try persistAccounts()
        try persistUI()
    }

    public func moveSidebarAccount(id: UUID, direction: String, showArchived: Bool, selected: UUID?) throws {
        _ = try get(id)
        let visible = orderedAccounts().filter { account in
            config.matchesPlatform(account: account, view: ui.platformView) &&
                (!account.archived || showArchived || account.id == selected)
        }
        guard let index = visible.firstIndex(where: { $0.id == id }) else { return }
        let neighborIndex = direction == "up" ? index - 1 : index + 1
        guard visible.indices.contains(neighborIndex) else { return }
        var order = orderedAccounts().map(\.id)
        let from = order.firstIndex(of: id)!
        let to = order.firstIndex(of: visible[neighborIndex].id)!
        order.swapAt(from, to)
        ui.sidebarOrder = order
        try persistUI()
    }

    public func setSidebarCollapsed(_ value: Bool) throws {
        ui.sidebarCollapsed = value
        try persistUI()
    }

    public func setPlatformView(_ view: String) throws {
        guard view == "all" || config.knownPlatform(view) else { throw StoreError.invalidAccount }
        ui.platformView = view
        try persistUI()
    }

    public func setTheme(_ theme: String) throws {
        guard config.knownTheme(theme) else { throw StoreError.invalidAccount }
        ui.theme = theme
        try persistUI()
    }

    public func setRefreshMinutes(_ minutes: Int) throws {
        guard [0, 15, 30, 60, 1440].contains(minutes) else { throw StoreError.invalidAccount }
        ui.refreshMinutes = minutes
        try persistUI()
    }

    public func setShowArchived(_ value: Bool) throws {
        ui.showArchived = value
        try persistUI()
    }

    public func isPaused(_ id: UUID) -> Bool {
        ui.pausedAccountIds.contains(id)
    }

    public func setPaused(_ id: UUID, paused: Bool) throws {
        _ = try get(id)
        if paused {
            if !ui.pausedAccountIds.contains(id) { ui.pausedAccountIds.append(id) }
        } else {
            ui.pausedAccountIds.removeAll { $0 == id }
        }
        try persistUI()
    }

    public func saveWebResume(_ states: [AccountWebResume]) throws {
        ui.webResume = states
        try persistUI()
    }

    public func setResume(accountId: UUID, url: String?) throws {
        let account = try get(accountId)
        let safe = url.flatMap { URLPolicy.safeResumeURL($0, platform: account.platform ?? "coze") }
        ui.resume = ResumePointer(accountId: accountId, url: safe)
        try persistUI()
    }

    public func startupSelection() -> (accountId: UUID, url: String?)? {
        let visible = orderedAccounts().filter { !$0.archived && config.matchesPlatform(account: $0, view: ui.platformView) }
        guard !visible.isEmpty else { return nil }
        let picked = visible.first(where: { $0.id == ui.resume?.accountId }) ?? visible[0]
        let url = picked.id == ui.resume?.accountId ? ui.resume?.url : nil
        return (picked.id, url)
    }

    public func persistAccounts() throws {
        do {
            let validated = try Self.validateAccounts(accounts)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try AtomicFileWriter.write(try encoder.encode(validated) + Data("\n".utf8), to: paths.accountsFile)
            accounts = validated; committedAccounts = validated
        } catch {
            if let committedAccounts { accounts = committedAccounts }
            throw error
        }
    }
    public func persistUI() throws {
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            try AtomicFileWriter.write(try encoder.encode(ui) + Data("\n".utf8), to: paths.uiStateFile)
            committedUI = ui
        } catch {
            if let committedUI { ui = committedUI }
            throw error
        }
    }

    private static func normalizeUI(_ ui: UIState, accounts: [AccountRecord], config: SharedConfig) -> UIState {
        let ids = Set(accounts.map(\.id))
        var copy = ui
        copy.sidebarOrder = copy.sidebarOrder.filter { ids.contains($0) }
        if !config.knownTheme(copy.theme) { copy.theme = "classic" }
        if copy.platformView != "all" && !config.knownPlatform(copy.platformView) { copy.platformView = "all" }
        if ![0, 15, 30, 60, 1440].contains(copy.refreshMinutes) { copy.refreshMinutes = 0 }
        if let resume = copy.resume, !ids.contains(resume.accountId) { copy.resume = nil }
        copy.pausedAccountIds = copy.pausedAccountIds.filter { ids.contains($0) }
        copy.webResume = copy.webResume.filter { ids.contains($0.accountId) }
        return copy
    }

    public static func validateAccounts(_ accounts: [AccountRecord]) throws -> [AccountRecord] {
        var seen = Set<String>()
        return try accounts.map { account in
            let id = account.id.uuidString.lowercased()
            guard account.id != UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
                  !seen.contains(id),
                  !account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  account.name.count <= 80 else { throw StoreError.invalidAccount }
            seen.insert(id)
            return account
        }
    }
}

public enum AtomicFileWriter {
    public static func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let attrs = try? fm.attributesOfItem(atPath: url.path) {
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { throw POSIXError(.EISDIR) }
        }
        let tmp = dir.appendingPathComponent(".tmp.\(UUID().uuidString).\(url.lastPathComponent)")
        let fd = open(tmp.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close(); try? fm.removeItem(at: tmp) }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard rename(tmp.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
