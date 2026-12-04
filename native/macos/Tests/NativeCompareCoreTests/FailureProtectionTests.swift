import XCTest
@testable import NativeCompareCore

final class FailureProtectionTests: XCTestCase {
    func testSocketPathFitsDarwinLimit() throws {
        let identity = try AppIdentity.load()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("long-nonsecret-native-test-" + String(repeating: "x", count: 100))
        let paths = try DataPaths(root: root, identity: identity)
        XCTAssertLessThan(paths.controlSocket.path.utf8.count, 104)
    }
    func testMalformedUIIsPreserved() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("native-ui-invalid-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let config = try SharedConfig.load()
        let paths = try DataPaths(root: root, identity: config.identity)
        _ = try AccountStore(paths: paths, config: config)
        let invalid = Data("{invalid".utf8)
        try invalid.write(to: paths.uiStateFile)
        XCTAssertThrowsError(try AccountStore(paths: paths, config: config))
        XCTAssertEqual(try Data(contentsOf: paths.uiStateFile), invalid)
    }
    func testMetadataWriteFailureRollsBackMemory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("native-save-failure-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let config = try SharedConfig.load()
        let paths = try DataPaths(root: root, identity: config.identity)
        let store = try AccountStore(paths: paths, config: config)
        let original = store.accounts
        try FileManager.default.moveItem(at: paths.accountsFile, to: paths.root.appendingPathComponent("accounts.original"))
        try FileManager.default.createDirectory(at: paths.accountsFile, withIntermediateDirectories: false)
        try Data("block".utf8).write(to: paths.accountsFile.appendingPathComponent("keep"))
        XCTAssertThrowsError(try store.edit(id: original[0].id, name: "should not commit", note: "", useProfileName: false, avatarMode: nil, customAvatar: nil))
        XCTAssertEqual(store.accounts, original)
    }
    func testSymlinkRootAndEncodedCredentialQueryRefused() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("native-guard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try DataPaths(root: link, identity: AppIdentity.load()))
        XCTAssertThrowsError(try URLPolicy.pageURL("https://www.coze.cn/?%74oken=abc"))
        XCTAssertThrowsError(try URLPolicy.accountPageURL("https://www.doubao.com:444/chat/", platform: "doubao", homeByPlatform: ["doubao": "https://www.doubao.com/chat/"]))
    }
}
