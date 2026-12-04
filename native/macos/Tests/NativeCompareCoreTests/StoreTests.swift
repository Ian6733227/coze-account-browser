import XCTest
@testable import NativeCompareCore

final class StoreTests: XCTestCase {
    func testFixedNumberingSurvivesReorder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("native-compare-test-\(UUID().uuidString)", isDirectory: true)
        let identity = try AppIdentity.load()
        let paths = try DataPaths(root: root, identity: identity)
        let config = try SharedConfig.load()
        let store = try AccountStore(paths: paths, config: config)
        let firstId = store.accounts[0].id
        let secondId = store.accounts[1].id
        try store.moveSidebarAccount(id: firstId, direction: "down", showArchived: false, selected: nil)
        XCTAssertEqual(store.accounts[0].id, firstId)
        XCTAssertEqual(store.accountNumber(for: firstId), 1)
        XCTAssertEqual(store.accountNumber(for: secondId), 2)
    }
}