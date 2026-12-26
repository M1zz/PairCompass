import XCTest

/// '코드 새로 만들기' 는 이어진 사람을 끊으므로 먼저 묻는다. 그만두면 코드가 그대로고, 만들겠다고 해야 바뀐다.
final class NewCodeTests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "권한") { alert in
            for label in ["앱을 사용하는 동안 허용", "Allow While Using App", "허용", "Allow"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-LocationConsent", "YES"]
        app.launch()
    }

    private var code: XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label MATCHES '^[A-Z0-9]{4}-[A-Z0-9]{4}$'")).firstMatch
    }

    func testAsksBeforeReplacingTheCode() {
        let start = app.buttons["새로 시작하기"].firstMatch
        if start.waitForExistence(timeout: 10) {
            start.tap()
            app.tap()   // 권한 창이 있으면 위에서 받는다
        }
        app.buttons["그룹"].firstMatch.tap()
        XCTAssertTrue(code.waitForExistence(timeout: 30))
        let old = code.label

        let newCode = app.buttons["코드 새로 만들기"].firstMatch
        for _ in 0..<12 where !(newCode.exists && newCode.isHittable) { app.swipeUp(velocity: .slow) }
        newCode.tap()
        let confirm = app.buttons["새 코드 만들기"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "묻지 않고 코드를 바꿨다")
        XCTAssertTrue(app.staticTexts["지금 코드는 더 쓸 수 없어요. 이미 보냈다면 새 코드를 다시 보내 주세요."].exists)

        // 바깥을 눌러 그만두면 그대로
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertEqual(code.label, old)

        newCode.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let changed = expectation(for: NSPredicate { [unowned self] _, _ in code.exists && code.label != old },
                                  evaluatedWith: nil)
        wait(for: [changed], timeout: 30)
    }
}
