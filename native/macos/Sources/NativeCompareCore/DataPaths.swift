import Foundation
import CryptoKit

public struct DataPaths: Sendable {
    public let root: URL
    public let identity: AppIdentity

    public init(root: URL, identity: AppIdentity) throws {
        let raw = root.standardizedFileURL.path
        let canonical = raw.hasPrefix("/var/") ? "/private" + raw : (raw.hasPrefix("/tmp/") ? "/private" + raw : raw)
        let resolved = URL(fileURLWithPath: canonical, isDirectory: true)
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
        let candidate = candidateRoot.standardizedFileURL
        let oldRoot = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent(identity.electronDataDirName).standardizedFileURL.path
        func fail(_ message: String) throws {
            throw NSError(domain: "NativeCompare", code: 10, userInfo: [NSLocalizedDescriptionKey: message])
        }
        guard candidate.path != "/", candidate.path != fm.homeDirectoryForCurrentUser.path,
              !candidate.pathComponents.contains(identity.electronDataDirName),
              candidate.path != oldRoot, !candidate.path.hasPrefix(oldRoot + "/") else {
            try fail("不能使用旧版资料目录或系统父目录。")
            return
        }
        // No symlink in any existing ancestor, including dangling symlinks.
        var cursor = candidate
        while cursor.path != "/" {
            if let attrs = try? fm.attributesOfItem(atPath: cursor.path), attrs[.type] as? FileAttributeType == .typeSymbolicLink {
                try fail("资料目录不能经过符号链接。")
            }
            cursor.deleteLastPathComponent()
        }
        if fm.fileExists(atPath: candidate.path) {
            let attrs = try fm.attributesOfItem(atPath: candidate.path)
            guard attrs[.type] as? FileAttributeType == .typeDirectory,
                  (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else {
                try fail("资料目录类型或归属不正确。")
                return
            }
            let marker = candidate.appendingPathComponent(identity.candidateRootMarker)
            if fm.fileExists(atPath: marker.path) {
                let attrs = try fm.attributesOfItem(atPath: marker.path)
                guard attrs[.type] as? FileAttributeType == .typeRegular,
                      (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
                      let info = try? JSONDecoder().decode(CandidateRootMarker.self, from: Data(contentsOf: marker)),
                      info.appId == identity.appId, info.owner == String(getuid()) else {
                    try fail("资料目录的应用标识或归属不匹配。")
                    return
                }
            } else if !(try fm.contentsOfDirectory(atPath: candidate.path)).isEmpty {
                // Explicit per-run harness marker is accepted only at its exact created root.
                let owner = candidate.appendingPathComponent("ownership-manifest.json")
                let info = (try? Data(contentsOf: owner)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                guard (info?["dataRoot"] as? String).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == candidate.path,
                      (info?["bundleId"] as? String)?.hasPrefix(identity.bundleId + ".qa.") == true else {
                    try fail("非空目录没有本应用的归属标记。")
                    return
                }
            }
        }
    }
}
