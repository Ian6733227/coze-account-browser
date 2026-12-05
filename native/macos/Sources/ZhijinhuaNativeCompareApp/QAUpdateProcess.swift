import Foundation
import CryptoKit
import NativeCompareCore

/// Runs only from the freshly staged, uniquely named QA application bundles.
enum QAUpdateProcess {
    struct WindowReadiness {
        let root: URL
        let plan: UpdateInstallPlan
        let version: String
        let bundleId: String

        func record() throws {
            let refuse = FileManager.default.fileExists(atPath: root.appendingPathComponent("refuse-ready.marker").path)
            let pid = ProcessInfo.processInfo.processIdentifier
            if refuse {
                try AtomicFileWriter.write(Data(String(pid).utf8), to: root.appendingPathComponent("unready-child.pid"))
            }
            let fields = ["nonce": refuse ? "invalid-test-nonce" : plan.nonce, "version": version,
                          "bundleId": bundleId, "dataRoot": root.path, "windowReady": "true", "pid": String(pid)]
            try AtomicFileWriter.write(JSONSerialization.data(withJSONObject: fields), to: root.appendingPathComponent("ready.json"))
        }
    }

    static func windowReadiness(path: String) throws -> WindowReadiness {
        let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        let target = root.appendingPathComponent("Target.app")
        let info = try AppIdentity.load()
        let plan = try JSONDecoder().decode(UpdateInstallPlan.self, from: Data(contentsOf: root.appendingPathComponent("plan.json")))
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let version = try UpdateNativeInstaller.plistValue(app: bundle, key: "CFBundleShortVersionString")
        guard bundle.path == target.path, let bundleId = Bundle.main.bundleIdentifier,
              plan.bundleId == bundleId, plan.appId == info.appId, plan.target == target.path,
              plan.candidateDataRoot == root.path, plan.readyMarker == root.appendingPathComponent("ready.json").path,
              plan.result == root.appendingPathComponent("result.json").path, plan.version == version else {
            throw UpdateError.manifestRejected("合成重启身份与目录不匹配")
        }
        try UpdateNativeInstaller.verifyQAPlan(plan: plan, root: root, identity: info)
        return WindowReadiness(root: root, plan: plan, version: version, bundleId: bundleId)
    }

    static func stageArchive(path: String) async -> Int32 {
        do {
            let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
            let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
            let identity = try AppIdentity.load()
            guard root.lastPathComponent.hasPrefix("native-updater-qa-"),
                  bundle.path == root.appendingPathComponent("Target.app").path,
                  let bundleId = Bundle.main.bundleIdentifier,
                  bundleId.hasPrefix(identity.bundleId + ".qa."),
                  let download = UpdateQADownloadContract(markerURL: root.appendingPathComponent("qa-download.marker")) else { return 1 }
            let nonce = try String(contentsOf: root.appendingPathComponent("OWNED.marker"), encoding: .utf8)
            let proof = try String(contentsOf: root.appendingPathComponent("persistence.txt"), encoding: .utf8)
            guard nonce == proof, !nonce.isEmpty else { return 1 }

            guard var values = try JSONSerialization.jsonObject(with: JSONEncoder().encode(identity)) as? [String: Any] else { return 1 }
            values["bundleId"] = bundleId
            let qaIdentity = try JSONDecoder().decode(AppIdentity.self, from: JSONSerialization.data(withJSONObject: values))
            let paths = try DataPaths(root: root.appendingPathComponent("DownloadData"), identity: qaIdentity)
            try paths.ensureRoot()
            let archive = try Data(contentsOf: root.appendingPathComponent("download.zip"), options: .mappedIfSafe)
            let hash = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
            let key = Curve25519.Signing.PrivateKey()
            let der = Data([0x30,0x2a,0x30,0x05,0x06,0x03,0x2b,0x65,0x70,0x03,0x21,0x00]) + key.publicKey.rawRepresentation
            func envelope(hash: String) throws -> SignedUpdateEnvelope {
                let manifest = UpdateManifest(schema: 1, appId: identity.appId, platform: "darwin", arch: "arm64", version: "0.1.1",
                    size: archive.count, sha256: hash, urls: [download.allowedOrigin.appendingPathComponent("payload.zip").absoluteString])
                let payload = try JSONEncoder().encode(manifest)
                return SignedUpdateEnvelope(payload: payload.base64EncodedString(), signature: try key.signature(for: payload).base64EncodedString())
            }
            var wrongBytesRejected = false
            do {
                _ = try await NativeUpdateService.checkAndStage(envelope: envelope(hash: String(repeating: "0", count: 64)),
                    paths: paths, identity: qaIdentity, trustAnchor: .qaEphemeral(publicKeyDER: der), qaDownload: download)
            } catch let UpdateError.downloadRejected(reason) {
                wrongBytesRejected = reason.contains("SHA256")
            }
            guard wrongBytesRejected else { return 2 }
            let stage = try await NativeUpdateService.checkAndStage(envelope: envelope(hash: hash),
                paths: paths, identity: qaIdentity, trustAnchor: .qaEphemeral(publicKeyDER: der), qaDownload: download)
            let original = root.appendingPathComponent("Incoming.app")
            let diff = Process()
            diff.executableURL = URL(fileURLWithPath: "/usr/bin/diff")
            diff.arguments = ["-qr", original.path, stage.path]
            try diff.run()
            diff.waitUntilExit()
            guard diff.terminationStatus == 0 else { return 2 }
            let receipt = ["sha256": hash, "staged": stage.path, "wrongBytesRejected": "true"]
            try AtomicFileWriter.write(JSONSerialization.data(withJSONObject: receipt), to: root.appendingPathComponent("download-proof.json"))
            return 0
        } catch {
            fputs("QA update staging: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    static func run(command: String, path: String) -> Int32 {
        do {
            let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
            let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
            let identity = try AppIdentity.load()
            guard bundle.path == root.appendingPathComponent("Target.app").path,
                  let bundleId = Bundle.main.bundleIdentifier,
                  bundleId.hasPrefix(identity.bundleId + ".qa.") else { return 1 }

            let marker = root.appendingPathComponent("OWNED.marker")
            let nonce = try String(contentsOf: marker, encoding: .utf8)
            let originalData = try String(contentsOf: root.appendingPathComponent("persistence.txt"), encoding: .utf8)
            guard nonce == originalData else { return 1 }
            let target = bundle
            let backup = root.appendingPathComponent("quarantine/Backup.app")
            let helper = root.appendingPathComponent("Helper.app/Contents/MacOS/ZhijinhuaNativeCompare")
            let resultFile = root.appendingPathComponent("result.json")
            let readyFile = root.appendingPathComponent("ready.json")
            let receiptFile = root.appendingPathComponent("shutdown.json")
            let quarantine = root.appendingPathComponent("quarantine")
            let planFile = root.appendingPathComponent("plan.json")
            let runningVersion = try UpdateNativeInstaller.plistValue(app: target, key: "CFBundleShortVersionString")

            if command == "--qa-update-old" {
                guard runningVersion == "0.1.0" else { return 1 }
                let downloadReceipt = root.appendingPathComponent("download-proof.json")
                let proof = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: downloadReceipt))
                guard proof["wrongBytesRejected"] == "true", let path = proof["staged"] else {
                    throw UpdateError.manifestRejected("下载测试收据无效")
                }
                let incoming = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
                let expectedRoot = root.appendingPathComponent("DownloadData", isDirectory: true).resolvingSymlinksInPath()
                guard incoming.pathExtension == "app",
                      incoming.deletingLastPathComponent().deletingLastPathComponent().pathComponents == expectedRoot.pathComponents else {
                    throw UpdateError.manifestRejected("下载包不在本次隔离测试目录")
                }
                let pid = ProcessInfo.processInfo.processIdentifier
                let started = Date().timeIntervalSince1970
                let plan = UpdateInstallPlan(
                    target: target.path, incoming: incoming.path, backup: backup.path,
                    oldVersion: runningVersion, version: "0.1.1",
                    expected: try UpdateNativeInstaller.fingerprint(app: target), pid: pid,
                    started: "", shutdown: receiptFile.path, nonce: nonce,
                    result: resultFile.path, relaunchArgs: ["--qa-update-ready", root.path],
                    helperPath: helper.path, readyMarker: readyFile.path,
                    lockPath: root.appendingPathComponent("update.lock").path,
                    appId: identity.appId, bundleId: bundleId, candidateDataRoot: root.path,
                    shutdownStartedAt: started, shutdownPid: pid, quarantineRoot: quarantine.path,
                    incomingFingerprint: try UpdateNativeInstaller.fingerprint(app: incoming)
                )
                try UpdateNativeInstaller.verifyQAPlan(plan: plan, root: root, identity: identity)
                let receipt = ShutdownReceipt(nonce: nonce, at: Date().timeIntervalSince1970,
                    dataRoot: root.path, pid: pid, owner: String(getuid()), startedAt: started)
                try AtomicFileWriter.write(JSONEncoder().encode(receipt), to: receiptFile)
                try AtomicFileWriter.write(JSONEncoder().encode(plan), to: planFile)
            } else {
                let plan = try JSONDecoder().decode(UpdateInstallPlan.self, from: Data(contentsOf: planFile))
                try UpdateNativeInstaller.verifyQAPlan(plan: plan, root: root, identity: identity)
                guard command == "--qa-update-rollback", runningVersion == plan.oldVersion else { return 4 }
                try AtomicFileWriter.write(Data(runningVersion.utf8), to: root.appendingPathComponent("rollback-launch.txt"))
            }
            return 0
        } catch {
            fputs("QA updater: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }
}
