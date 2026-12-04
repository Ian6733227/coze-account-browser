import Foundation

public struct ProfileSnapshot: Codable, Equatable, Sendable {
    public var name: String
    public var avatar: String
    public var syncedAt: Double

    public init(name: String = "", avatar: String = "", syncedAt: Double = 0) {
        self.name = name
        self.avatar = avatar
        self.syncedAt = syncedAt
    }
}

public struct AccountRecord: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var platform: String?
    public var profileNamePreference: Bool?
    public var name: String
    public var note: String
    public var archived: Bool
    public var useProfileName: Bool
    public var avatarMode: String
    public var customAvatar: String
    public var profile: ProfileSnapshot

    public var displayName: String {
        if useProfileName, !profile.name.isEmpty { return profile.name }
        return name
    }

    public var displayAvatar: String {
        switch avatarMode {
        case "custom": return customAvatar
        case "default": return ""
        default: return profile.avatar
        }
    }
}

public struct TabResumeState: Codable, Equatable, Sendable {
    public var tabId: String
    public var url: String
    public var primary: Bool
    public init(tabId: String, url: String, primary: Bool) { self.tabId = tabId; self.url = url; self.primary = primary }
}

public struct AccountWebResume: Codable, Equatable, Sendable {
    public var accountId: UUID
    public var tabs: [TabResumeState]
    public var activeTabId: String?
    public init(accountId: UUID, tabs: [TabResumeState], activeTabId: String?) { self.accountId = accountId; self.tabs = tabs; self.activeTabId = activeTabId }
}

public struct UIState: Codable, Equatable, Sendable {
    public var sidebarCollapsed: Bool
    public var resume: ResumePointer?
    public var sidebarOrder: [UUID]
    public var platformView: String
    public var theme: String
    public var refreshMinutes: Int
    public var showArchived: Bool
    public var pausedAccountIds: [UUID]
    public var webResume: [AccountWebResume]

    public init(
        sidebarCollapsed: Bool = false,
        resume: ResumePointer? = nil,
        sidebarOrder: [UUID] = [],
        platformView: String = "all",
        theme: String = "classic",
        refreshMinutes: Int = 0,
        showArchived: Bool = false,
        pausedAccountIds: [UUID] = [],
        webResume: [AccountWebResume] = []
    ) {
        self.sidebarCollapsed = sidebarCollapsed
        self.resume = resume
        self.sidebarOrder = sidebarOrder
        self.platformView = platformView
        self.theme = theme
        self.refreshMinutes = refreshMinutes
        self.showArchived = showArchived
        self.pausedAccountIds = pausedAccountIds
        self.webResume = webResume
    }
}

public struct ResumePointer: Codable, Equatable, Sendable {
    public var accountId: UUID
    public var url: String?
}

public enum AvatarMode: String {
    case sync
    case custom
}
