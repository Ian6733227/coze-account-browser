import Foundation
import NativeCompareCore

/// Runs only from the freshly staged, uniquely named QA application bundles.
enum QAUpdateProcess {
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
            let incoming = root.appendingPathComponent("Incoming.app")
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
                if command == "--qa-update-ready" {
                    guard runningVersion == plan.version,
                          !FileManager.default.fileExists(atPath: root.appendingPathComponent("refuse-ready.marker").path) else { return 2 }
                    let fields = ["nonce": nonce, "version": runningVersion, "bundleId": bundleId, "dataRoot": root.path]
                    try AtomicFileWriter.write(JSONSerialization.data(withJSONObject: fields), to: readyFile)
                } else {
                    guard command == "--qa-update-rollback", runningVersion == plan.oldVersion else { return 4 }
                    try AtomicFileWriter.write(Data(runningVersion.utf8), to: root.appendingPathComponent("rollback-launch.txt"))
                }
            }
            return 0
        } catch {
            fputs("QA updater: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }
}
