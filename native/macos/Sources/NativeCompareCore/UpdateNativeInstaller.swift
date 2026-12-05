import Foundation
import CryptoKit
import Darwin

public struct UpdateInstallPlan: Codable, Sendable {
    public let target: String
    public let incoming: String
    public let backup: String
    public let oldVersion: String
    public let version: String
    public let expected: String
    public let pid: Int32
    public let started: String
    public let shutdown: String
    public let nonce: String
    public let result: String?
    public let relaunchArgs: [String]?
    public let helperPath: String?
    public let readyMarker: String?
    public let lockPath: String?
    public let appId: String?
    public let bundleId: String?
    public let candidateDataRoot: String?
    public let shutdownStartedAt: TimeInterval?
    public let shutdownPid: Int32?
    public let quarantineRoot: String?
    public let incomingFingerprint: String?

    public init(
        target: String, incoming: String, backup: String, oldVersion: String, version: String,
        expected: String, pid: Int32, started: String, shutdown: String, nonce: String,
        result: String? = nil, relaunchArgs: [String]? = nil,
        helperPath: String? = nil, readyMarker: String? = nil, lockPath: String? = nil,
        appId: String? = nil, bundleId: String? = nil, candidateDataRoot: String? = nil,
        shutdownStartedAt: TimeInterval? = nil, shutdownPid: Int32? = nil, quarantineRoot: String? = nil, incomingFingerprint: String? = nil
    ) {
        self.target = target
        self.incoming = incoming
        self.backup = backup
        self.oldVersion = oldVersion
        self.version = version
        self.expected = expected
        self.pid = pid
        self.started = started
        self.shutdown = shutdown
        self.nonce = nonce
        self.result = result
        self.relaunchArgs = relaunchArgs
        self.helperPath = helperPath
        self.readyMarker = readyMarker
        self.lockPath = lockPath
        self.appId = appId
        self.bundleId = bundleId
        self.candidateDataRoot = candidateDataRoot
        self.shutdownStartedAt = shutdownStartedAt
        self.shutdownPid = shutdownPid
        self.quarantineRoot = quarantineRoot
        self.incomingFingerprint = incomingFingerprint
    }
}

public struct CodesignReport: Sendable {
    public let adHoc: Bool
    public let authority: String?
}

public enum UpdateNativeInstaller {
    public static func fingerprint(app: URL) throws -> String {
        var statBuf = stat()
        guard stat(app.path, &statBuf) == 0 else {
            throw UpdateError.invalidFormat("stat 失败")
        }
        let dev = statBuf.st_dev
        let inode = statBuf.st_ino
        let version = try plistValue(app: app, key: "CFBundleShortVersionString")
        let bundleId = try plistValue(app: app, key: "CFBundleIdentifier")
        let exec = try mainExecutable(in: app)
        let execHash = SHA256.hash(data: try Data(contentsOf: exec)).map { String(format: "%02x", $0) }.joined()
        let resources = app.appendingPathComponent("Contents/Resources/update-public-key.pem")
        let keyHash: String
        if FileManager.default.fileExists(atPath: resources.path) {
            keyHash = SHA256.hash(data: try Data(contentsOf: resources)).map { String(format: "%02x", $0) }.joined()
        } else {
            keyHash = ""
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: app.path)
        let size = attrs[.size] as? Int64 ?? 0
        let payload: [String: Any] = [
            "dev": dev, "ino": inode, "bundleId": bundleId, "version": version,
            "execSha256": execHash, "keySha256": keyHash, "size": size, "path": app.path
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return data.base64EncodedString()
    }

    public static func mainExecutable(in app: URL) throws -> URL {
        let name = try plistValue(app: app, key: "CFBundleExecutable")
        return app.appendingPathComponent("Contents/MacOS/\(name)")
    }

    public static func verifyBundle(app: URL, expectedVersion: String, expectedBundleId: String) throws {
        let bundleId = try plistValue(app: app, key: "CFBundleIdentifier")
        let version = try plistValue(app: app, key: "CFBundleShortVersionString")
        guard bundleId == expectedBundleId, version == expectedVersion else {
            throw UpdateError.manifestRejected("安装包身份不匹配")
        }
        let exec = try mainExecutable(in: app)
        guard FileManager.default.fileExists(atPath: exec.path) else {
            throw UpdateError.manifestRejected("缺少可执行文件")
        }
        _ = try codesignReport(app: app)
    }

    public static func verifyMachOArm64(app: URL) throws {
        let exec = try mainExecutable(in: app)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/file")
        proc.arguments = [exec.path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        try proc.run()
        proc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard out.contains("arm64") else {
            throw UpdateError.manifestRejected("非 arm64 二进制")
        }
    }

    public static func codesignReport(app: URL) throws -> CodesignReport {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        proc.arguments = ["--verify", "--deep", "--strict", app.path]
        let verifyPipe = Pipe()
        proc.standardOutput = verifyPipe
        proc.standardError = verifyPipe
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw UpdateError.manifestRejected("codesign 验证失败")
        }
        let dv = Process()
        dv.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        dv.arguments = ["-dv", app.path]
        let dvPipe = Pipe()
        dv.standardError = dvPipe
        try dv.run()
        dv.waitUntilExit()
        let detail = String(data: dvPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let adHoc = detail.contains("Signature=adhoc") || detail.contains("adhoc")
        let authority = detail.split(separator: "\n").first { $0.contains("Authority=") }.map(String.init)
        return CodesignReport(adHoc: adHoc, authority: authority)
    }

    public static func execute(plan: UpdateInstallPlan, identity: AppIdentity) throws -> [String: String] {
        guard let root = plan.candidateDataRoot, let helper = plan.helperPath,
              let bundleId = plan.bundleId, plan.appId == identity.appId, plan.pid > 0,
              let running = Bundle.main.executableURL?.resolvingSymlinksInPath(),
              running.path == URL(fileURLWithPath: helper).resolvingSymlinksInPath().path else {
            throw UpdateError.manifestRejected("更新助手运行身份不匹配")
        }
        let base = URL(fileURLWithPath: root, isDirectory: true)
        let resolved = base.resolvingSymlinksInPath().path
        let outputs = [plan.shutdown, plan.readyMarker, plan.lockPath, plan.result]
        guard outputs.allSatisfy({ path in
            guard let path else { return false }
            let url = URL(fileURLWithPath: path)
            return url.deletingLastPathComponent().resolvingSymlinksInPath().path == resolved
        }), plan.readyMarker.map({ !FileManager.default.fileExists(atPath: $0) }) == true else {
            throw UpdateError.manifestRejected("更新回执路径无效或已占用")
        }
        if bundleId.hasPrefix(identity.bundleId + ".qa.") {
            try verifyQAPlan(plan: plan, root: base, identity: identity)
        } else {
            guard bundleId == identity.bundleId, UpdateVerifier.checkFeedPublished(config: UpdateVerifier.loadUpdateConfig()) else {
                throw UpdateError.manifestRejected("原生正式更新通道尚未启用")
            }
        }
        let quarantine = URL(fileURLWithPath: plan.quarantineRoot ?? URL(fileURLWithPath: plan.backup).deletingLastPathComponent().path, isDirectory: true)
        try UpdateInstallPlanValidator.validate(
            target: URL(fileURLWithPath: plan.target),
            incoming: URL(fileURLWithPath: plan.incoming),
            backup: URL(fileURLWithPath: plan.backup),
            identity: identity,
            quarantineRoot: quarantine
        )
        if let helper = plan.helperPath {
            guard FileManager.default.fileExists(atPath: helper) else {
                throw UpdateError.invalidFormat("helper 不存在")
            }
        }
        try waitForShutdown(plan: plan)
        let lockPath = plan.lockPath ?? URL(fileURLWithPath: plan.target).deletingLastPathComponent().appendingPathComponent(".update.lock").path
        let lockFD = try acquireExclusiveLock(path: lockPath)
        defer {
            close(lockFD)
            try? FileManager.default.removeItem(atPath: lockPath)
        }
        guard try fingerprint(app: URL(fileURLWithPath: plan.target)) == plan.expected else {
            throw UpdateError.manifestRejected("CAS 指纹不匹配")
        }
        guard let expectedIncoming = plan.incomingFingerprint,
              try fingerprint(app: URL(fileURLWithPath: plan.incoming)) == expectedIncoming else {
            throw UpdateError.manifestRejected("入包指纹变化")
        }
        return try installLocked(plan: plan, bundleId: bundleId)
    }

    public static func install(plan: UpdateInstallPlan, bundleId: String) throws -> [String: String] {
        let identity = try AppIdentity.load()
        guard plan.bundleId == nil || plan.bundleId == identity.bundleId else {
            throw UpdateError.manifestRejected("plan bundleId 不匹配")
        }
        return try execute(plan: plan, identity: identity)
    }

    private static func installLocked(plan: UpdateInstallPlan, bundleId: String) throws -> [String: String] {
        let target = URL(fileURLWithPath: plan.target)
        let incoming = URL(fileURLWithPath: plan.incoming)
        let backup = URL(fileURLWithPath: plan.backup)
        let quarantine = URL(fileURLWithPath: plan.quarantineRoot ?? backup.deletingLastPathComponent().path, isDirectory: true)
        try FileManager.default.createDirectory(at: quarantine, withIntermediateDirectories: false)
        try verifyBundle(app: target, expectedVersion: plan.oldVersion, expectedBundleId: bundleId)
        try verifyBundle(app: incoming, expectedVersion: plan.version, expectedBundleId: bundleId)
        guard !FileManager.default.fileExists(atPath: backup.path) else {
            throw UpdateError.manifestRejected("backup 已存在")
        }
        var moved = false
        var launched: Process?
        do {
            try FileManager.default.moveItem(at: target, to: backup)
            moved = true
            try FileManager.default.moveItem(at: incoming, to: target)
            try verifyBundle(app: target, expectedVersion: plan.version, expectedBundleId: bundleId)
            let child = try startApp(target: target, args: plan.relaunchArgs ?? ["--data-root", plan.candidateDataRoot!])
            launched = child
            try waitReady(plan: plan, bundleId: bundleId, child: child)
            return ["phase": "installed", "version": plan.version, "backup": plan.backup]
        } catch {
            guard moved else { throw error }
            if let launched { try stopUnreadyChild(launched) }
            try rollback(plan: plan, moved: true, quarantine: quarantine)
            if bundleId.contains(".qa.") {
                let child = try startApp(target: target, args: ["--qa-update-rollback", plan.candidateDataRoot!])
                child.waitUntilExit()
                guard child.terminationStatus == 0 else { throw UpdateError.manifestRejected("回退版本无法启动") }
            } else {
                _ = try startApp(target: target, args: ["--data-root", plan.candidateDataRoot!])
            }
            return ["phase": "rolled_back", "version": plan.oldVersion, "reason": error.localizedDescription]
        }
    }

    public static func verifyQAPlan(plan: UpdateInstallPlan, root: URL, identity: AppIdentity) throws {
        let resolved = root.resolvingSymlinksInPath()
        let attrs = try FileManager.default.attributesOfItem(atPath: resolved.path)
        let owned = resolved.appendingPathComponent("OWNED.marker")
        let markerAttrs = try FileManager.default.attributesOfItem(atPath: owned.path)
        let paths: [String?] = [plan.target, plan.incoming, plan.backup, plan.helperPath, plan.quarantineRoot,
                                plan.shutdown, plan.result, plan.readyMarker, plan.lockPath]
        guard resolved.lastPathComponent.hasPrefix("native-updater-qa-"),
              (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              (attrs[.posixPermissions] as? NSNumber)?.intValue == 0o700,
              markerAttrs[.type] as? FileAttributeType == .typeRegular,
              try String(contentsOf: owned, encoding: .utf8) == plan.nonce,
              plan.bundleId?.hasPrefix(identity.bundleId + ".qa.") == true,
              paths.allSatisfy({ value in
                  guard let value else { return false }
                  let path = URL(fileURLWithPath: value).standardizedFileURL
                  return path.path.hasPrefix(resolved.path + "/") && path.resolvingSymlinksInPath().path == path.path
              }) else { throw UpdateError.manifestRejected("超出合成更新目录") }
    }

    private static func startApp(target: URL, args: [String]) throws -> Process {
        let proc = Process()
        proc.executableURL = try mainExecutable(in: target)
        proc.arguments = args
        try proc.run()
        return proc
    }

    private static func waitReady(plan: UpdateInstallPlan, bundleId: String, child: Process) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        let ready = URL(fileURLWithPath: plan.readyMarker!)
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let bytes = try? Data(contentsOf: ready),
               let fields = try JSONSerialization.jsonObject(with: bytes) as? [String: String] {
                guard fields["nonce"] == plan.nonce, fields["version"] == plan.version,
                      fields["bundleId"] == bundleId, fields["dataRoot"] == plan.candidateDataRoot else {
                    throw UpdateError.manifestRejected("新程序就绪回执不匹配")
                }
                return
            }
            if !child.isRunning { throw UpdateError.manifestRejected("新程序未就绪即退出") }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw UpdateError.manifestRejected("新程序就绪超时")
    }

    private static func stopUnreadyChild(_ child: Process) throws {
        if child.isRunning { child.terminate() }
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while child.isRunning {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw UpdateError.manifestRejected("新程序未退出。已保留当前程序和回退备份，尚未换回旧版本。")
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    private static func rollback(plan: UpdateInstallPlan, moved: Bool, quarantine: URL) throws {
        let target = URL(fileURLWithPath: plan.target)
        let backup = URL(fileURLWithPath: plan.backup)
        let failed = quarantine.appendingPathComponent("failed-\(UUID().uuidString).app")
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.moveItem(at: target, to: failed)
        }
        if moved, FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.moveItem(at: backup, to: target)
        }
    }

    public static func waitForShutdown(plan: UpdateInstallPlan) throws {
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            if processGone(plan.pid) { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        guard processGone(plan.pid) else {
            throw UpdateError.shutdownMismatch("等待退出超时")
        }
        let receipt = try ShutdownReceiptReader.read(url: URL(fileURLWithPath: plan.shutdown))
        try ShutdownReceiptReader.validate(receipt: receipt, plan: plan)
        let age = Date().timeIntervalSince1970 - receipt.at
        guard receipt.owner == String(getuid()), receipt.pid == plan.pid, (0...600).contains(age),
              let expectedStart = plan.shutdownStartedAt, let start = receipt.startedAt, abs(expectedStart - start) < 1 else {
            throw UpdateError.shutdownMismatch("退出收据不完整、归属不匹配或过期")
        }
    }

    private static func processGone(_ pid: Int32) -> Bool {
        guard pid > 0 else { return true }
        let r = kill(pid, 0)
        if r == 0 { return false }
        return errno == ESRCH
    }

    private static func acquireExclusiveLock(path: String) throws -> Int32 {
        let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            throw UpdateError.manifestRejected("无法获取独占锁")
        }
        return fd
    }

    public static func plistValue(app: URL, key: String) throws -> String {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        let data = try Data(contentsOf: plist)
        let plistObj = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let dict = plistObj as? [String: Any], let value = dict[key] as? String else {
            throw UpdateError.invalidFormat("Info.plist 缺少 \(key)")
        }
        return value
    }
}
