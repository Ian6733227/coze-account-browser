import Foundation
import CryptoKit

public struct DataPaths: Sendable {
    public let root: URL
    public let identity: AppIdentity

    public init(root: URL, identity: AppIdentity) throws {
        let resolved = root.standardizedFileURL
        try CandidateRootGuard.validate(candidateRoot: resolved, identity: identity)
        self.root = resolved
        self.identity = identity
    }

    public static func defaultRoot(identity: AppIdentity) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent(identity.dataDirName, isDirectory: true)
    }

    public var accountsFile: URL { root.appendingPathComponent("accounts.json") }
    public var uiStateFile: URL { root.appendingPathComponent("ui-state.json") }
    public var markerFile: URL { root.appendingPathComponent(identity.candidateRootMarker) }
    public var lockFile: URL { root.appendingPathComponent(".single-instance.lock") }
    public var sessionsDirectory: URL { root.appendingPathComponent("Sessions", isDirectory: true) }

    public func sessionDirectory(accountId: UUID) -> URL {
        sessionsDirectory.appendingPathComponent(accountId.uuidString.lowercased(), isDirectory: true)
    }

    public var rootDigest: String {
        let path = (try? FileManager.default.destinationOfSymbolicLink(atPath: root.path)) ?? root.path
        let hash = SHA256.hash(data: Data(path.utf8))
        return hash.map { String(format: "%02x", $0) }.joined().prefix(16).lowercased()
    }

    public var controlDirectory: URL {
        let name = "zhijinhua-native-compare-\(getuid())-\(rootDigest)"
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name, isDirectory: true)
    }

    public var controlSocket: URL { controlDirectory.appendingPathComponent("control.sock") }
    public var controlMarker: URL { controlDirectory.appendingPathComponent("endpoint.json") }

    public func ensureRoot() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        if !FileManager.default.fileExists(atPath: markerFile.path) {
            let marker = CandidateRootMarker(appId: identity.appId, owner: String(getuid()), createdAt: Date().timeIntervalSince1970)
            let data = try JSONEncoder().encode(marker)
            try data.write(to: markerFile, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: markerFile.path)
        }
    }
}

public struct CandidateRootMarker: Codable {
    public let appId: String
    public let owner: String
    public let createdAt: TimeInterval
}

public enum CandidateRootGuard {
    public static func validate(candidateRoot: URL, identity: AppIdentity) throws {
        let fm = FileManager.default
        let electronDefault = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent(identity.electronDataDirName, isDirectory: true)
        if candidateRoot.standardizedFileURL == electronDefault.standardizedFileURL {
            throw NSError(domain: "NativeCompare", code: 10, userInfo: [NSLocalizedDescriptionKey: "不能使用 Electron 默认资料目录。"])
        }
        let resolved = try fm.resolvingSymlinksInPath(candidateRoot.path)
        let electronResolved = try fm.resolvingSymlinksInPath(electronDefault.path)
        if resolved == electronResolved {
            throw NSError(domain: "NativeCompare", code: 11, userInfo: [NSLocalizedDescriptionKey: "资料目录不能指向 Electron 目录。"])
        }
    }
}