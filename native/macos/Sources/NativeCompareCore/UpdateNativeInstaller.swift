import Foundation
import CryptoKit

public struct UpdateInstallPlan: Codable {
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
}

public enum UpdateNativeInstaller {
    public static func fingerprint(app: URL) throws -> String {
        let attrs = try FileManager.default.attributesOfItem(atPath: app.path)
        guard let type = attrs[.type] as? FileAttributeType, type == .typeDirectory else {
            throw NSError(domain: "NativeCompare", code: 40, userInfo: [NSLocalizedDescriptionKey: "应用路径无效"])
        }
        let version = try plistValue(app: app, key: "CFBundleShortVersionString")
        let sig = app.appendingPathComponent("Contents/_CodeSignature/CodeResources")
        let hash = SHA256.hash(data: try Data(contentsOf: sig))
        let digest = hash.map { String(format: "%02x", $0) }.joined()
        let dev = (attrs[.systemFileNumber] as? NSNumber)?.intValue ?? 0
        return try JSONSerialization.data(withJSONObject: [dev, app.path, version, digest]).base64EncodedString()
    }

    public static func verifyBundle(app: URL, expectedVersion: String, expectedBundleId: String) throws {
        let bundleId = try plistValue(app: app, key: "CFBundleIdentifier")
        let version = try plistValue(app: app, key: "CFBundleShortVersionString")
        guard bundleId == expectedBundleId, version == expectedVersion else {
            throw NSError(domain: "NativeCompare", code: 41, userInfo: [NSLocalizedDescriptionKey: "安装包身份不匹配"])
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        proc.arguments = ["--verify", "--deep", "--strict", app.path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw NSError(domain: "NativeCompare", code: 42, userInfo: [NSLocalizedDescriptionKey: "codesign 验证失败"])
        }
    }

    public static func install(plan: UpdateInstallPlan, bundleId: String) throws -> [String: String] {
        let target = URL(fileURLWithPath: plan.target)
        let incoming = URL(fileURLWithPath: plan.incoming)
        let backup = URL(fileURLWithPath: plan.backup)
        let parent = target.deletingLastPathComponent()
        guard ["/Applications", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
            .contains(parent.path) else {
            throw NSError(domain: "NativeCompare", code: 43, userInfo: [NSLocalizedDescriptionKey: "目标必须在 Applications 目录"])
        }
        guard try fingerprint(app: target) == plan.expected else {
            throw NSError(domain: "NativeCompare", code: 44, userInfo: [NSLocalizedDescriptionKey: "应用指纹已变化"])
        }
        try verifyBundle(app: target, expectedVersion: plan.oldVersion, expectedBundleId: bundleId)
        try verifyBundle(app: incoming, expectedVersion: plan.version, expectedBundleId: bundleId)
        let lock = parent.appendingPathComponent(".\(target.lastPathComponent).update.lock")
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lock) }
        var moved = false
        do {
            if FileManager.default.fileExists(atPath: backup.path) {
                throw NSError(domain: "NativeCompare", code: 45, userInfo: [NSLocalizedDescriptionKey: "回退位置已存在"])
            }
            try FileManager.default.moveItem(at: target, to: backup)
            moved = true
            try FileManager.default.moveItem(at: incoming, to: target)
            try verifyBundle(app: target, expectedVersion: plan.version, expectedBundleId: bundleId)
            return ["phase": "installed", "version": plan.version, "backup": plan.backup]
        } catch {
            if moved {
                if FileManager.default.fileExists(atPath: target.path) {
                    try? FileManager.default.moveItem(at: target, to: parent.appendingPathComponent("failed-update.app"))
                }
                if !FileManager.default.fileExists(atPath: target.path) {
                    try? FileManager.default.moveItem(at: backup, to: target)
                }
            }
            throw error
        }
    }

    public static func waitForShutdown(plan: UpdateInstallPlan) throws {
        let deadline = Date().addingTimeInterval(90)
        var exited = false
        while Date() < deadline {
            if kill(plan.pid, 0) != 0 { exited = true; break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        guard exited else {
            throw NSError(domain: "NativeCompare", code: 46, userInfo: [NSLocalizedDescriptionKey: "等待退出超时"])
        }
        let text = try String(contentsOf: URL(fileURLWithPath: plan.shutdown), encoding: .utf8)
        guard text.trimmingCharacters(in: .whitespacesAndNewlines) == plan.nonce else {
            throw NSError(domain: "NativeCompare", code: 47, userInfo: [NSLocalizedDescriptionKey: "退出收据未确认"])
        }
    }

    private static func plistValue(app: URL, key: String) throws -> String {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        let data = try Data(contentsOf: plist)
        let plistObj = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let dict = plistObj as? [String: Any], let value = dict[key] as? String else {
            throw NSError(domain: "NativeCompare", code: 48)
        }
        return value
    }
}