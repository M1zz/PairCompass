import XCTest

/// 동의 화면과 만나기 약속을 화면으로 끝까지 따라간다. 체험 모드라 상대가 몇 초 뒤 좋다고 답한다.
final class MeetupFlowTests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-proOverride", "unlock"]
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPromiseGoesFromUnansweredToAgreed() {
        // 저장된 그룹과 상관없이 체험에서 시작한다.
        app.launchArguments += ["-demoMode", "YES", "-mySlot", "1", "-isSharing", "YES", "-LocationConsent", "YES"]
        app.launch()
        app.tabBars.buttons["그룹"].tap()
        let make = app.buttons.matching(NSPredicate(format: "label CONTAINS '약속 잡기'")).firstMatch
        for _ in 0..<12 where !(make.exists && make.isHittable) { app.swipeUp(velocity: .slow) }
        shot("group")
        make.tap()
        let send = app.buttons["약속 보내기"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        shot("new")
        send.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '미체결'"))
            .firstMatch.waitForExistence(timeout: 5))
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if alert.waitForExistence(timeout: 2) { alert.buttons.element(boundBy: 1).tap() }
        shot("waiting")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '체결'"))
            .firstMatch.waitForExistence(timeout: 25), "상대가 답하면 체결로 바뀐다")
        shot("agreed")
        app.buttons["닫기"].tap()
        app.tabBars.buttons["마주보기"].tap()
        sleep(1)
        shot("compass")
    }

    func testConsentIsAskedAndCanWait() {
        // 이미 그룹에 있던 사람: 새 버전을 처음 열면 묻는다.
        app.launchArguments += ["-AskConsent", "YES"]
        app.launch()
        let start = app.buttons["시작하기"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        shot("consent")
        XCTAssertFalse(start.isEnabled, "모두 고르기 전에는 시작할 수 없다")
        app.buttons["모두 동의해요"].tap()
        XCTAssertTrue(start.isEnabled)
        app.buttons["약관 보기"].tap()
        XCTAssertTrue(app.staticTexts["1. 사업자"].waitForExistence(timeout: 5))
        shot("terms")
        app.buttons["닫기"].tap()
        app.buttons["나중에 할게요"].tap()
        XCTAssertTrue(start.waitForNonExistence(timeout: 5))
    }
}
