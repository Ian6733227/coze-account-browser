import XCTest
@testable import NativeCompareCore
final class CLIArgumentsTests: XCTestCase {
    func testExistingJsonCallsAndLimits() throws {
        let parsed = try CLIParser(args: ["tool", "switch", "久耐 中文🙂", "--json", "--timeout", "100"])
        XCTAssertEqual(parsed.account, "久耐 中文🙂"); XCTAssertEqual(parsed.timeout, 0.1)
        XCTAssertTrue(try CLIParser(args: ["tool", "sidebar", "collapse", "--json"]).collapsed == true)
        XCTAssertTrue(try CLIParser(args: ["tool", "sidebar", "expand"]).collapsed == false)
        XCTAssertEqual(try CLIParser(args: ["tool", "status", "--timeout", "30000"]).timeout, 30)
        XCTAssertEqual(try CLIParser(args: ["tool", "status", "--timeout", "1e3"]).timeout, 1)
    }
    func testInvalidInputRejectedBeforeSideEffects() {
        for args in [["sidebar", "garbage"], ["status", "extra"], ["--data-root"], ["--timeout", "99"], ["--timeout", "30001"], ["--timeout", "100.1"], ["--account", "--json"], ["switch", "1", "--account", "2"], ["unknown"]] {
            XCTAssertThrowsError(try CLIParser(args: ["tool"] + args), "\(args)")
        }
    }
}
