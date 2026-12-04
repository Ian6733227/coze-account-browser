import XCTest
import CryptoKit
@testable import NativeCompareCore

private struct FixtureTransport: UpdateManifestTransport {
    let map: [URL: Data]
    init(_ map: [URL: Data]) { self.map = map }

    func fetch(from url: URL) throws -> Data {
        guard let data = map[url] else { throw UpdateError.downloadRejected("fixture miss") }
        return data
    }
}

private func ephemeralKeypair() throws -> (Curve25519.Signing.PrivateKey, Data) {
    let key = Curve25519.Signing.PrivateKey()
    let der = Data([0x30,0x2a,0x30,0x05,0x06,0x03,0x2b,0x65,0x70,0x03,0x21,0x00]) + key.publicKey.rawRepresentation
    return (key, der)
}

private func sign(manifest: UpdateManifest, key: Curve25519.Signing.PrivateKey) throws -> Data {
    let payload = try JSONEncoder().encode(manifest)
    let signature = try key.signature(for: payload)
    let envelope = SignedUpdateEnvelope(payload: payload.base64EncodedString(), signature: signature.base64EncodedString())
    return try JSONEncoder().encode(envelope)
}

final class UpdaterTests: XCTestCase {
    func testSemVerAndSHA256Validation() throws {
        let manifest = UpdateManifest(
            schema: 1, appId: "x", platform: "darwin", arch: "arm64",
            version: "1.0", size: 1, sha256: "not-hex", urls: ["https://example.com/x"]
        )
        XCTAssertThrowsError(try UpdateVerifier.validateManifest(
            manifest, expectedAppId: "x", platform: "darwin", arch: "arm64", trustAnchor: .production
        ))
    }

    func testProductionURLRejectsLoopback() {
        XCTAssertFalse(UpdateVerifier.allowsRuntimeDownloadURL("http://127.0.0.1:8080/x.zip"))
        XCTAssertFalse(UpdateVerifier.allowedProductionDownload("http://127.0.0.1/x"))
    }

    func testEphemeralSignVerifyRoundTrip() throws {
        let identity = try AppIdentity.load()
        let key = Curve25519.Signing.PrivateKey()
        let der = Data([0x30,0x2a,0x30,0x05,0x06,0x03,0x2b,0x65,0x70,0x03,0x21,0x00]) + key.publicKey.rawRepresentation
        let manifest = UpdateManifest(
            schema: 1, appId: identity.appId, platform: "darwin", arch: "arm64",
            version: "0.1.1", size: 100, sha256: String(repeating: "a", count: 64),
            urls: ["http://127.0.0.1:49201/fake.zip"]
        )
        let payload = try JSONEncoder().encode(manifest)
        let signature = try key.signature(for: payload)
        let envelope = SignedUpdateEnvelope(payload: payload.base64EncodedString(), signature: signature.base64EncodedString())
        let verified = try UpdateVerifier.verify(
            envelope: envelope,
            expectedAppId: identity.appId,
            trustAnchor: .qaEphemeral(publicKeyDER: der)
        )
        XCTAssertEqual(verified.version, "0.1.1")
    }

    func testWrongKeyRejected() throws {
        let identity = try AppIdentity.load()
        let key1 = Curve25519.Signing.PrivateKey()
        let key2 = Curve25519.Signing.PrivateKey()
        let der2 = Data([0x30,0x2a,0x30,0x05,0x06,0x03,0x2b,0x65,0x70,0x03,0x21,0x00]) + key2.publicKey.rawRepresentation
        let manifest = UpdateManifest(
            schema: 1, appId: identity.appId, platform: "darwin", arch: "arm64",
            version: "0.1.1", size: 1, sha256: String(repeating: "b", count: 64),
            urls: ["https://soft.jiunai.tech/download/zhijinhua-native-compare-1"]
        )
        let payload = try JSONEncoder().encode(manifest)
        let signature = try key1.signature(for: payload)
        let envelope = SignedUpdateEnvelope(payload: payload.base64EncodedString(), signature: signature.base64EncodedString())
        XCTAssertThrowsError(try UpdateVerifier.verify(
            envelope: envelope, expectedAppId: identity.appId, trustAnchor: .qaEphemeral(publicKeyDER: der2)
        ))
    }

    func testShutdownReceiptJSONValidation() throws {
        let plan = UpdateInstallPlan(
            target: "/Applications/X.app", incoming: "/tmp/in.app", backup: "/tmp/bak.app",
            oldVersion: "0.1.0", version: "0.1.1", expected: "fp", pid: 42,
            started: "", shutdown: "/tmp/r.json", nonce: "n1",
            candidateDataRoot: "/tmp/data", shutdownStartedAt: 100, shutdownPid: 42
        )
        let receipt = ShutdownReceipt(nonce: "n1", at: 101, dataRoot: "/tmp/data", pid: 42, owner: "1", startedAt: 100)
        XCTAssertNoThrow(try ShutdownReceiptReader.validate(receipt: receipt, plan: plan))
        let bad = ShutdownReceipt(nonce: "other", at: 101, dataRoot: "/tmp/data", pid: 42)
        XCTAssertThrowsError(try ShutdownReceiptReader.validate(receipt: bad, plan: plan))
    }

    func testQADownloadContractFromMarker() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("qa-download.marker")
        try JSONSerialization.data(withJSONObject: ["allowedOrigin": "http://127.0.0.1:49201"]).write(to: marker)
        let contract = try XCTUnwrap(UpdateQADownloadContract(markerURL: marker))
        XCTAssertTrue(contract.allows("http://127.0.0.1:49201/blob.zip"))
        XCTAssertFalse(contract.allows("http://127.0.0.2:49201/blob.zip"))
    }

    func testUnpublishedChannelSkipsNetwork() async {
        let identity = try! AppIdentity.load()
        XCTAssertFalse(UpdateVerifier.checkFeedPublished(config: UpdateVerifier.loadUpdateConfig()))
        let outcome = await NativeUpdateClient.check(identity: identity, preferences: UpdatePreferences())
        XCTAssertEqual(outcome.phase, .channelUnpublished)
    }

    func testUnpublishedChannelPreventsManualDownload() async throws {
        let identity = try AppIdentity.load()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("native-update-test-\(UUID().uuidString)")
        let paths = try DataPaths(root: directory, identity: identity)
        let envelope = SignedUpdateEnvelope(payload: "", signature: "")
        do {
            _ = try await NativeUpdateService.downloadForManualInstall(envelope: envelope, source: .server, paths: paths, identity: identity)
            XCTFail("unpublished download enabled")
        } catch let UpdateError.manifestRejected(message) {
            XCTAssertEqual(message, "原生更新尚未发布")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testManifestCheckAvailableAndCurrent() async throws {
        let identity = try AppIdentity.load()
        let (priv, pubDer) = try ephemeralKeypair()
        let newer = UpdateManifest(
            schema: 1, appId: identity.appId, platform: "darwin", arch: "arm64",
            version: "9.9.9", size: 1, sha256: String(repeating: "c", count: 64),
            urls: ["https://soft.jiunai.tech/download/zhijinhua-native-compare-1"]
        )
        let same = UpdateManifest(
            schema: 1, appId: identity.appId, platform: "darwin", arch: "arm64",
            version: identity.version, size: 1, sha256: String(repeating: "d", count: 64),
            urls: ["https://soft.jiunai.tech/download/zhijinhua-native-compare-2"]
        )
        let feedURL = try NativeUpdateClient.feedConfig(platform: "darwin", arch: "arm64").serverFeed
        let githubURL = try XCTUnwrap(URL(string: "https://github.com/Ian6733227/coze-account-browser/releases/latest/download/update-native-macos-arm64.json"))
        let transport = FixtureTransport([
            feedURL: try sign(manifest: newer, key: priv),
        ])
        // Override published gate by using injected transport (tests only).
        let available = await NativeUpdateClient.check(
            identity: identity,
            preferences: UpdatePreferences(source: .server),
            transport: transport,
            trustAnchor: .qaEphemeral(publicKeyDER: pubDer)
        )
        if case .available(let version, _) = available.phase {
            XCTAssertEqual(version, "9.9.9")
            XCTAssertNotNil(available.envelope)
        } else {
            XCTFail("expected available got \(available.phase)")
        }
        let fallback = await NativeUpdateClient.check(
            identity: identity,
            preferences: UpdatePreferences(source: .auto),
            transport: FixtureTransport([githubURL: try sign(manifest: newer, key: priv)]),
            trustAnchor: .qaEphemeral(publicKeyDER: pubDer)
        )
        XCTAssertEqual(fallback.phase, .available(version: "9.9.9", resolvedSource: .github))
        let transport2 = FixtureTransport([feedURL: try sign(manifest: same, key: priv)])
        let current = await NativeUpdateClient.check(
            identity: identity,
            preferences: UpdatePreferences(source: .server),
            transport: transport2,
            trustAnchor: .qaEphemeral(publicKeyDER: pubDer)
        )
        XCTAssertEqual(current.phase, .current)
        XCTAssertNil(current.envelope)
    }

    func testInvalidSignatureOriginOversizedDowngrade() async throws {
        let identity = try AppIdentity.load()
        let (priv, pubDer) = try ephemeralKeypair()
        let feedURL = try NativeUpdateClient.feedConfig(platform: "darwin", arch: "arm64").serverFeed
        let badOrigin = UpdateManifest(
            schema: 1, appId: identity.appId, platform: "darwin", arch: "arm64",
            version: "9.9.9", size: 1, sha256: String(repeating: "e", count: 64),
            urls: ["https://evil.example/x"]
        )
        let downgrade = UpdateManifest(
            schema: 1, appId: identity.appId, platform: "darwin", arch: "arm64",
            version: "0.0.1", size: 1, sha256: String(repeating: "f", count: 64),
            urls: ["https://soft.jiunai.tech/download/zhijinhua-native-compare-3"]
        )
        XCTAssertThrowsError(try UpdateVerifier.validateManifest(
            badOrigin, expectedAppId: identity.appId, platform: "darwin", arch: "arm64", trustAnchor: .production
        ))
        let originOutcome = await NativeUpdateClient.check(
            identity: identity,
            preferences: UpdatePreferences(source: .server),
            transport: FixtureTransport([feedURL: try sign(manifest: badOrigin, key: priv)]),
            trustAnchor: .qaEphemeral(publicKeyDER: pubDer)
        )
        if case .error = originOutcome.phase {} else { XCTFail("signed manifest with disallowed package origin") }
        let downOutcome = await NativeUpdateClient.check(
            identity: identity,
            preferences: UpdatePreferences(source: .server),
            transport: FixtureTransport([feedURL: try sign(manifest: downgrade, key: priv)]),
            trustAnchor: .qaEphemeral(publicKeyDER: pubDer)
        )
        XCTAssertEqual(downOutcome.phase, .current)
        let oversized = Data(repeating: 0x7b, count: NativeUpdateClient.maxManifestBytes + 1)
        let bigOutcome = await NativeUpdateClient.check(
            identity: identity,
            preferences: UpdatePreferences(source: .server),
            transport: FixtureTransport([feedURL: oversized]),
            trustAnchor: .qaEphemeral(publicKeyDER: pubDer)
        )
        if case .error = bigOutcome.phase {} else { XCTFail("oversized") }
        let (_, wrongDer) = try ephemeralKeypair()
        let signed = try sign(
            manifest: UpdateManifest(
                schema: 1, appId: identity.appId, platform: "darwin", arch: "arm64",
                version: "9.9.9", size: 1, sha256: String(repeating: "a", count: 64),
                urls: ["https://soft.jiunai.tech/download/zhijinhua-native-compare-4"]
            ),
            key: priv
        )
        let sigOutcome = await NativeUpdateClient.check(
            identity: identity,
            preferences: UpdatePreferences(source: .server),
            transport: FixtureTransport([feedURL: signed]),
            trustAnchor: .qaEphemeral(publicKeyDER: wrongDer)
        )
        if case .error = sigOutcome.phase {} else { XCTFail("signature") }
    }

    func testArchiveWithoutAppRejected() throws {
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).zip")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        let junk = FileManager.default.temporaryDirectory.appendingPathComponent("j-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: junk)
        proc.arguments = ["-q", zip.path, junk.path]
        proc.currentDirectoryURL = FileManager.default.temporaryDirectory
        try proc.run()
        proc.waitUntilExit()
        defer { try? FileManager.default.removeItem(at: zip); try? FileManager.default.removeItem(at: junk) }
        XCTAssertThrowsError(try ArchiveInspector.validateZip(at: zip))
    }
}
