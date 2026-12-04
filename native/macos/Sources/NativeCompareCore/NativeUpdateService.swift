import Foundation

/// Checks signed manifest, stages bundle under user-writable candidate root. No public feed fetch when unpublished.
public enum NativeUpdateService {
    public static func checkAndStage(envelope: SignedUpdateEnvelope, paths: DataPaths, identity: AppIdentity) throws -> URL {
        let manifest = try UpdateVerifier.verify(
            envelope: envelope,
            expectedAppId: identity.appId,
            platform: "darwin",
            arch: "arm64"
        )
        let stage = paths.root.appendingPathComponent(".native-update-\(manifest.version)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        let receipt = stage.appendingPathComponent("staged-manifest.json")
        let data = try JSONEncoder().encode(manifest)
        try AtomicFileWriter.write(data, to: receipt)
        return stage
    }

    public static func prepareHelperPlan(
        targetApp: URL,
        incoming: URL,
        backup: URL,
        paths: DataPaths,
        oldVersion: String,
        newVersion: String,
        pid: Int32,
        shutdownFile: URL,
        nonce: String
    ) throws -> UpdateInstallPlan {
        let expected = try UpdateNativeInstaller.fingerprint(app: targetApp)
        return UpdateInstallPlan(
            target: targetApp.path,
            incoming: incoming.path,
            backup: backup.path,
            oldVersion: oldVersion,
            version: newVersion,
            expected: expected,
            pid: pid,
            started: "",
            shutdown: shutdownFile.path,
            nonce: nonce,
            result: paths.root.appendingPathComponent("update-result.json").path,
            relaunchArgs: ["--data-root", paths.root.path]
        )
    }
}