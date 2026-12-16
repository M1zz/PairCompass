import XCTest

/// 핵심 기능: 스토어 설명이 약속한 일을 처음부터 결과까지 따라간다(한국어 고정).
final class QACoreTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// "한 사람이 그룹을 만들고 코드를 보냅니다" — 코드가 생기고, 그룹 화면에 내가 방장으로 있다.
    func testCreateGroupGivesShareableCode() {
        let app = QA.launch(self)
        QA.fresh(app)
        let code = QA.createGroup(app)
        XCTAssertTrue(app.staticTexts["상대를 기다리고 있어요"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["코드 보내기"].firstMatch.exists, "코드 보내기 버튼이 없다")
        QA.tab(app, "그룹")
        XCTAssertTrue(app.staticTexts[code].firstMatch.exists, "그룹 화면에 같은 코드(\(code))가 없다")
        XCTAssertTrue(QA.scrollTo(app, app.staticTexts["방장"].firstMatch), "멤버에 방장인 내가 없다")
        QA.dump(app, "create", in: self)
    }

    /// 코드 보내기를 누르면 공유 창이 뜬다(보내기 직전까지만).
    func testShareCodeOpensShareSheet() {
        let app = QA.launch(self)
        QA.fresh(app)
        _ = QA.createGroup(app)
        let code = app.staticTexts.matching(QA.codePredicate).firstMatch.label
        app.buttons["코드 보내기"].firstMatch.tap()
        // 앱의 초대 카드: 제목 · 코드 · 보내기 (보내기는 누르지 않는다 — 바깥으로 나가는 일)
        XCTAssertTrue(app.staticTexts["초대 보내기"].waitForExistence(timeout: 8), "초대 보내기 창이 뜨지 않았다")
        XCTAssertGreaterThanOrEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", code)).count, 2, "초대 카드에 내 코드가 없다")
        XCTAssertTrue(app.buttons["보내기"].exists)
        for tab in ["글", "동영상", "이미지"] {
            app.buttons[tab].firstMatch.tap(); sleep(2)
            XCTAssertTrue(app.buttons["보내기"].exists, "\(tab) 칸에서 보내기가 사라졌다")
        }
        QA.dump(app, "share", in: self)
        app.buttons["닫기"].firstMatch.tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["초대 보내기"].exists, "닫기를 눌러도 초대 창이 남아 있다")
    }

    /// 없는 코드를 넣으면 들어가지지 않고 이유가 보인다.
    func testWrongCodeIsRejected() {
        let app = QA.launch(self)
        QA.fresh(app)
        QA.tab(app, "그룹")
        let field = app.textFields["코드 8자리"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("ZZZZ9Q9Q")
        let enter = app.buttons["들어가기"].firstMatch
        XCTAssertTrue(enter.waitForExistence(timeout: 5))
        XCTAssertTrue(enter.isEnabled, "코드 8자리를 넣어도 들어가기가 켜지지 않는다")
        enter.tap()
        sleep(10)
        QA.dump(app, "wrongcode", in: self)
        defer { QA.fresh(app) }
        XCTAssertFalse(app.staticTexts["내 그룹"].exists, "없는 코드인데 그룹에 들어가졌다")
        XCTAssertFalse(app.buttons["그룹 나가기"].exists, "없는 코드인데 그룹에 들어가졌다")
    }

    /// "혼자 먼저 체험해 보기로 가상의 친구와 마주보기를 미리 해 볼 수 있어요"
    func testSoloTrialShowsPretendFriend() {
        let app = QA.launch(self)
        QA.fresh(app)
        let solo = app.buttons["혼자 먼저 체험해 보기"].firstMatch
        XCTAssertTrue(solo.waitForExistence(timeout: 10))
        solo.tap()
        sleep(5)
        QA.dump(app, "solo", in: self)
        XCTAssertFalse(app.buttons["새로 시작하기"].exists, "체험을 눌렀는데 첫 화면 그대로다")
        let km = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'km'")).firstMatch
        XCTAssertTrue(km.waitForExistence(timeout: 10), "가상의 친구까지 거리가 보이지 않는다")
        QA.fresh(app)
        QA.dump(app, "solo-ended", in: self)
        XCTAssertTrue(app.buttons["새로 시작하기"].waitForExistence(timeout: 10), "체험 끝내기 뒤 첫 화면으로 돌아오지 않는다")
    }

    /// 그룹을 나가면 첫 화면으로 돌아가고, 다시 켜도 그대로다.
    func testLeaveGroupReturnsToStart() {
        let app = QA.launch(self)
        QA.fresh(app)
        _ = QA.createGroup(app)
        QA.fresh(app)
        XCTAssertTrue(app.buttons["새로 시작하기"].waitForExistence(timeout: 10), "나간 뒤 첫 화면이 아니다")
        QA.relaunch(app)
        XCTAssertTrue(app.buttons["새로 시작하기"].waitForExistence(timeout: 10), "나간 그룹이 다시 켠 뒤 되살아났다")
    }

    /// Pro 가 잠긴 사람이 Pro 기능(나를 바라본 기록)을 누르면 요금제 안내가 뜬다.
    func testLockedProShowsPaywall() {
        let app = QA.launch(self, extra: ["-proOverride", "lock"])
        QA.fresh(app)
        _ = QA.createGroup(app)
        QA.tab(app, "그룹")
        let b = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '나를 바라본 기록'")).firstMatch
        let found = QA.scrollTo(app, b)
        QA.dump(app, "locked-row", in: self)
        XCTAssertTrue(found, "잠긴 상태에서 나를 바라본 기록 줄이 없다")
        b.tap(); sleep(3)
        QA.dump(app, "locked-history", in: self)
        let price = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '$' OR label CONTAINS '₩'")).firstMatch
        XCTAssertTrue(price.waitForExistence(timeout: 8), "잠긴 상태인데 요금제 안내가 없다")
        QA.back(app)
        QA.fresh(app)
    }
}
