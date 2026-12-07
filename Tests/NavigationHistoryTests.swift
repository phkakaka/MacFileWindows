import XCTest
@testable import MacFileWindows

final class NavigationHistoryTests: XCTestCase {
    func testPushBackForwardAndBranchTruncate() {
        let a = URL(fileURLWithPath: "/tmp/a")
        let b = URL(fileURLWithPath: "/tmp/b")
        let c = URL(fileURLWithPath: "/tmp/c")
        let d = URL(fileURLWithPath: "/tmp/d")

        var history = NavigationHistory(initialURL: a)
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        history.push(b)
        history.push(c)
        XCTAssertEqual(history.currentURL, c)
        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        XCTAssertEqual(history.goBack(), b)
        XCTAssertTrue(history.canGoForward)

        // 分支跳转应截断后续历史 c
        history.push(d)
        XCTAssertEqual(history.currentURL, d)
        XCTAssertFalse(history.canGoForward)
        XCTAssertEqual(history.entries, [a, b, d])

        XCTAssertEqual(history.goBack(), b)
        XCTAssertEqual(history.goForward(), d)
    }
}
