import XCTest
@testable import NativeCompareCore

final class URLPolicyTests: XCTestCase {
    func testCozeHomeAllowed() throws {
        let url = try URLPolicy.pageURL("https://www.coze.cn/")
        XCTAssertEqual(url, "https://www.coze.cn/")
    }

    func testAuthQueryRejected() {
        XCTAssertThrowsError(try URLPolicy.pageURL("https://www.coze.cn/?token=abc"))
    }

    func testSafeResumeStripsQuery() {
        let homes = ["coze": "https://www.coze.cn/"]
        let safe = URLPolicy.safeResumeURL("https://www.coze.cn/space/1?x=1#frag", platform: "coze", homeByPlatform: homes)
        XCTAssertEqual(safe, "https://www.coze.cn/space/1")
    }

    func testPlatformHomeOnly() throws {
        let homes = ["doubao": "https://www.doubao.com/chat/"]
        let url = try URLPolicy.accountPageURL("https://www.doubao.com/chat/", platform: "doubao", homeByPlatform: homes)
        XCTAssertEqual(url, "https://www.doubao.com/chat/")
    }
}