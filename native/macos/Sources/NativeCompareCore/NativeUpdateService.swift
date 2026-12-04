import Foundation
import CryptoKit

public enum NativeUpdateService {
    /// Verify signed manifest, download archive, validate, extract to a fresh UUID stage under `paths.root`.
    public static func checkAndStage(
        envelope: SignedUpdateEnvelope,
        paths: DataPaths,
        identity: AppIdentity,
        trustAnchor: UpdateTrustAnchor = .production,
        qaDownload: UpdateQADownloadContract? = nil
    ) async throws -> URL {
        try await stageArchive(envelope: envelope, paths: paths, identity: identity,
                               trustAnchor: trustAnchor, qaDownload: qaDownload, keepArchive: false).app
    }

    public static func downloadForManualInstall(envelope: SignedUpdateEnvelope, source: UpdateCheckSource,
                                                paths: DataPaths, identity: AppIdentity) async throws -> URL {
        guard UpdateVerifier.checkFeedPublished(config: UpdateVerifier.loadUpdateConfig()) else {
            throw UpdateError.manifestRejected("原生更新尚未发布")
        }
        let manifest = try UpdateVerifier.verify(envelope: envelope, expectedAppId: identity.appId)
        guard UpdateVersionOrdering.isNewer(manifest.version, than: identity.version) else {
            throw UpdateError.manifestRejected("更新版本不再高于当前版本")
        }
        return try await stageArchive(envelope: envelope, paths: paths, identity: identity,
                                      trustAnchor: .production, qaDownload: nil, keepArchive: true,
                                      preferredHost: source == .github ? "github.com" : "soft.jiunai.tech").archive
    }

    private static func stageArchive(envelope: SignedUpdateEnvelope, paths: DataPaths, identity: AppIdentity,
                                     trustAnchor: UpdateTrustAnchor, qaDownload: UpdateQADownloadContract?,
                                     keepArchive: Bool, preferredHost: String? = nil) async throws -> (app: URL, archive: URL) {
        let manifest = try UpdateVerifier.verify(
            envelope: envelope,
            expectedAppId: identity.appId,
            platform: "darwin",
            arch: "arm64",
            trustAnchor: trustAnchor
        )
        guard let downloadURL = manifest.urls.first(where: { preferredHost == nil || URL(string: $0)?.host == preferredHost }) else {
            throw UpdateError.downloadRejected("所选来源没有可用的下载地址")
        }
        switch trustAnchor {
        case .production:
            guard UpdateVerifier.allowsRuntimeDownloadURL(downloadURL) else {
                throw UpdateError.downloadRejected("运行时禁止该下载源")
            }
        case .qaEphemeral:
            guard let qa = qaDownload, qa.allows(downloadURL) else {
                throw UpdateError.downloadRejected("QA 下载契约无效")
            }
        }
        let work = paths.root.appendingPathComponent(".native-update-work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        let archive = work.appendingPathComponent("incoming.zip")
        let original = URL(string: downloadURL)!
        let downloader = ArchiveDownload(expected: manifest.size, digest: manifest.sha256, destination: archive) { url in
            switch trustAnchor {
            case .qaEphemeral: return qaDownload?.allows(url.absoluteString) == true
            case .production:
                if UpdateVerifier.allowedProductionDownload(url.absoluteString) { return true }
                return original.host == "github.com" && url.scheme == "https" && url.user == nil && url.password == nil && url.port == nil && ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host ?? "")
            }
        }
        try await downloader.start(url: original)
        try ArchiveInspector.validateZip(at: archive)
        let stage = paths.root.appendingPathComponent(".native-update-stage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        try ArchiveInspector.extractZip(at: archive, to: stage)
        let app = try ArchiveInspector.findSingleAppBundle(in: stage)
        let signReport = try UpdateNativeInstaller.codesignReport(app: app)
        if signReport.adHoc {
            fputs("candidate: codesign is ad-hoc, not Developer ID\n", stderr)
        }
        try UpdateNativeInstaller.verifyBundle(app: app, expectedVersion: manifest.version, expectedBundleId: identity.bundleId)
        try UpdateNativeInstaller.verifyMachOArm64(app: app)
        let receipt = stage.appendingPathComponent("staged-manifest.json")
        try AtomicFileWriter.write(try JSONEncoder().encode(manifest), to: receipt)
        if !keepArchive { try? FileManager.default.removeItem(at: work) }
        return (app, archive)
    }

    public static func copyHelperExecutable(from appBundle: URL, to helperURL: URL) throws {
        let exec = try UpdateNativeInstaller.mainExecutable(in: appBundle)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: helperURL.path) else { throw UpdateError.invalidFormat("helper 目标已存在") }
        try fm.copyItem(at: exec, to: helperURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperURL.path)
        let resources = appBundle.appendingPathComponent("Contents/Resources")
        if fm.fileExists(atPath: resources.path) {
            let destRes = helperURL.deletingLastPathComponent().appendingPathComponent("HelperResources.bundle")
            guard !fm.fileExists(atPath: destRes.path) else { throw UpdateError.invalidFormat("helper 资源目标已存在") }
            try fm.copyItem(at: resources, to: destRes)
        }
    }

    public static func prepareHelperPlan(
        targetApp: URL,
        incomingApp: URL,
        backup: URL,
        paths: DataPaths,
        identity: AppIdentity,
        oldVersion: String,
        newVersion: String,
        pid: Int32,
        shutdownFile: URL,
        nonce: String,
        helperPath: URL,
        readyMarker: URL,
        lockPath: URL,
        quarantineRoot: URL,
        shutdownStartedAt: TimeInterval
    ) throws -> UpdateInstallPlan {
        try UpdateInstallPlanValidator.validate(
            target: targetApp,
            incoming: incomingApp,
            backup: backup,
            identity: identity,
            quarantineRoot: quarantineRoot
        )
        let expected = try UpdateNativeInstaller.fingerprint(app: targetApp)
        return UpdateInstallPlan(
            target: targetApp.path,
            incoming: incomingApp.path,
            backup: backup.path,
            oldVersion: oldVersion,
            version: newVersion,
            expected: expected,
            pid: pid,
            started: ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: shutdownStartedAt)),
            shutdown: shutdownFile.path,
            nonce: nonce,
            result: paths.root.appendingPathComponent("update-result.json").path,
            relaunchArgs: ["--data-root", paths.root.path],
            helperPath: helperPath.path,
            readyMarker: readyMarker.path,
            lockPath: lockPath.path,
            appId: identity.appId,
            bundleId: identity.bundleId,
            candidateDataRoot: paths.root.path,
            shutdownStartedAt: shutdownStartedAt,
            shutdownPid: pid,
            quarantineRoot: quarantineRoot.path,
            incomingFingerprint: try UpdateNativeInstaller.fingerprint(app: incomingApp)
        )
    }
}

enum ArchiveInspector {
    static func validateZip(at zip: URL) throws {
        let bytes = try Data(contentsOf: zip, options: .mappedIfSafe)
        func u16(_ at: Int) throws -> Int {
            guard at >= 0, at + 2 <= bytes.count else { throw UpdateError.invalidFormat("ZIP 截断") }
            return Int(bytes[at]) | Int(bytes[at + 1]) << 8
        }
        func u32(_ at: Int) throws -> Int { try u16(at) | u16(at + 2) << 16 }
        var eocd: Int?
        if bytes.count >= 22 {
            let lower = max(0, bytes.count - 65557)
            for at in stride(from: bytes.count - 22, through: lower, by: -1) {
                if try u32(at) == 0x06054b50, at + 22 + (try u16(at + 20)) == bytes.count { eocd = at; break }
            }
        }
        guard let end = eocd, try u16(end + 4) == 0, try u16(end + 6) == 0,
              try u16(end + 8) == u16(end + 10) else { throw UpdateError.invalidFormat("ZIP 不支持分卷或 ZIP64") }
        let count = try u16(end + 10), offset = try u32(end + 16), centralSize = try u32(end + 12)
        guard count > 0, count <= 5000, offset + centralSize == end else { throw UpdateError.invalidFormat("ZIP 目录无效") }
        var cursor = offset, names = Set<String>(), rootName: String?, total: Int = 0
        for _ in 0..<count {
            guard try u32(cursor) == 0x02014b50 else { throw UpdateError.invalidFormat("ZIP 目录格式无效") }
            let flags = try u16(cursor + 8), method = try u16(cursor + 10)
            let compressed = try u32(cursor + 20), uncompressed = try u32(cursor + 24)
            let nameLength = try u16(cursor + 28), extra = try u16(cursor + 30), comment = try u16(cursor + 32)
            let attributes = try u32(cursor + 38), local = try u32(cursor + 42)
            guard cursor + 46 + nameLength + extra + comment <= end, nameLength > 0,
                  let name = String(data: bytes[(cursor + 46)..<(cursor + 46 + nameLength)], encoding: .utf8),
                  flags & 1 == 0, [0, 8].contains(method), !name.contains("\0"), !name.contains("\\"), !name.contains(":"), !name.hasPrefix("/") else {
                throw UpdateError.invalidFormat("ZIP 路径或编码不允许")
            }
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.allSatisfy({ $0 != "." && $0 != ".." }), let first = parts.first, first.hasSuffix(".app"),
                  rootName == nil || rootName == String(first), names.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw UpdateError.invalidFormat("ZIP 重复、越界或包含额外载荷")
            }
            rootName = String(first)
            let kind = (attributes >> 16) & 0xf000
            guard [0, 0x8000, 0x4000].contains(kind), uncompressed <= 128 * 1024 * 1024,
                  local < offset, try u32(local) == 0x04034b50 else { throw UpdateError.invalidFormat("ZIP 链接或特殊条目不允许") }
            let localLength = try u16(local + 26), localExtra = try u16(local + 28)
            guard localLength == nameLength, local + 30 + localLength + localExtra + compressed <= offset,
                  bytes[(local + 30)..<(local + 30 + localLength)] == bytes[(cursor + 46)..<(cursor + 46 + nameLength)] else {
                throw UpdateError.invalidFormat("ZIP 本地条目与目录不一致")
            }
            total += uncompressed
            guard total <= 1024 * 1024 * 1024 else { throw UpdateError.invalidFormat("ZIP 解压大小超限") }
            cursor += 46 + nameLength + extra + comment
        }
        guard cursor == end else { throw UpdateError.invalidFormat("ZIP 额外目录数据") }
    }

    static func extractZip(at zip: URL, to stage: URL) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-x", "-k", zip.path, stage.path]
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw UpdateError.invalidFormat("ditto 解压失败")
        }
    }

    static func findSingleAppBundle(in stage: URL) throws -> URL {
        let kids = try FileManager.default.contentsOfDirectory(at: stage, includingPropertiesForKeys: [.isDirectoryKey])
        let apps = kids.filter { $0.pathExtension == "app" }
        guard apps.count == 1 else { throw UpdateError.invalidFormat("stage 内 app 数量无效") }
        return apps[0]
    }
}

enum UpdateInstallPlanValidator {
    static func validate(target: URL, incoming: URL, backup: URL, identity: AppIdentity, quarantineRoot: URL) throws {
        let fm = FileManager.default
        func isApp(_ url: URL) -> Bool {
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && url.pathExtension == "app"
        }
        guard isApp(incoming) else { throw UpdateError.manifestRejected("incoming 不是 app") }
        let bundleId = try UpdateNativeInstaller.plistValue(app: incoming, key: "CFBundleIdentifier")
        if bundleId.contains("electron") || bundleId == identity.electronDataDirName {
            throw UpdateError.manifestRejected("拒绝 Electron bundle")
        }
        let parent = target.deletingLastPathComponent().standardizedFileURL.path
        let apps = "/Applications"
        let userApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        let qaOK = try isQATarget(target: target, root: quarantineRoot, identity: identity)
        guard parent == apps || parent == userApps || qaOK else {
            throw UpdateError.manifestRejected("目标路径不允许")
        }
        guard backup.deletingLastPathComponent().path == quarantineRoot.path || parent == apps || parent == userApps else {
            throw UpdateError.manifestRejected("backup 路径不允许")
        }
        _ = target
    }

    static func isQATarget(target: URL, root: URL, identity: AppIdentity) throws -> Bool {
        let ownerRoot = root.deletingLastPathComponent()
        let marker = ownerRoot.appendingPathComponent("OWNED.marker")
        guard FileManager.default.fileExists(atPath: marker.path),
              ownerRoot.lastPathComponent.hasPrefix("native-updater-qa-"),
              target.path.hasPrefix(ownerRoot.path + "/") else { return false }
        let bundleId = try UpdateNativeInstaller.plistValue(app: target, key: "CFBundleIdentifier")
        return bundleId.contains(".qa.")
    }
}
