import XCTest

/// 버튼: 주요 화면마다 누를 수 있는 것을 눌러, 반응 없음 · 죽음 · 막다른 화면을 잡는다(한국어 고정).
/// 결제 확정 · 바깥 링크(리뷰 · 개인정보 · 지원 페이지)는 누르지 않고 있는지만 본다.
final class QAButtonTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func alive(_ app: XCUIApplication, _ what: String) {
        XCTAssertEqual(app.state, .runningForeground, "\(what) 뒤 앱이 꺼졌다")
    }

    private func row(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        QA.tab(app, "그룹")
        let el = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        XCTAssertTrue(QA.scrollTo(app, el), "\(prefix) 줄이 없다")
        return el
    }

    /// 넘어가는 화면: 눌러서 제목이 바뀌고, 뒤로로 돌아올 수 있다.
    private func push(_ app: XCUIApplication, _ prefix: String, expect: String) {
        let el = row(app, prefix)
        el.tap()
        let shown = app.staticTexts[expect].firstMatch.waitForExistence(timeout: 8)
        XCTAssertTrue(shown, "\(prefix) 를 눌렀는데 \(expect) 화면이 뜨지 않는다")
        alive(app, prefix)
        let back = app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(back.exists, "\(prefix) 화면에서 돌아갈 버튼이 없다")
        back.tap(); sleep(1)
        XCTAssertTrue(app.buttons["그룹"].firstMatch.isHittable, "\(prefix) 에서 돌아오지 못했다")
    }

    func testGroupScreenRows() {
        let app = QA.launch(self)
        QA.fresh(app)
        _ = QA.createGroup(app)
        push(app, "함께 마주본 날", expect: "우리가 마주본 날")
        push(app, "나를 바라본 기록", expect: "나를 바라본 순간들")
        push(app, "Siri와 단축어", expect: "어느 쪽에 있나")
        push(app, "백업 및 복원", expect: "이 기기의 백업")
        push(app, "앞으로 만들 기능", expect: "만들고 있어요")
        push(app, "Pro 선물하기", expect: "고마운 사람에게 이 좋은 경험을 선물하세요")
        push(app, "개발자 응원하기", expect: "응원 단계")
        // 바깥 링크는 있는지만
        for l in ["리뷰 남기기", "개인정보 처리방침", "지원 페이지"] {
            let el = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", l)).firstMatch
            XCTAssertTrue(QA.scrollTo(app, el), "\(l) 가 없다")
        }
        QA.fresh(app)
    }

    func testFeedbackOpensAndCloses() {
        let app = QA.launch(self)
        let el = row(app, "피드백 보내기")
        el.tap(); sleep(3)
        QA.dump(app, "feedback", in: self)
        alive(app, "피드백 보내기")
        XCTAssertFalse(app.buttons["피드백 보내기"].firstMatch.isHittable && app.staticTexts["지원"].isHittable,
                       "피드백 보내기를 눌러도 아무 화면이 뜨지 않는다")
        QA.back(app)
        XCTAssertTrue(app.buttons["그룹"].firstMatch.waitForExistence(timeout: 5), "피드백 화면에서 돌아오지 못했다")
    }

    func testBackupNowAddsBackup() {
        let app = QA.launch(self)
        row(app, "백업 및 복원").tap()
        XCTAssertTrue(app.staticTexts["이 기기의 백업"].waitForExistence(timeout: 8))
        let before = app.buttons.matching(NSPredicate(format: "label CONTAINS '2026.51.1'")).count
        app.buttons["지금 백업"].tap(); sleep(4)
        QA.dump(app, "backup-now", in: self)
        alive(app, "지금 백업")
        let after = app.buttons.matching(NSPredicate(format: "label CONTAINS '2026.51.1'")).count
        XCTAssertGreaterThan(after, before, "지금 백업을 눌렀는데 백업 목록이 늘지 않았다 (\(before)→\(after))")
        // 파일로 내보내기: 저장 창이 뜨고 취소로 닫힌다
        app.buttons["파일로 내보내기"].tap(); sleep(3)
        QA.dump(app, "backup-export", in: self)
        alive(app, "파일로 내보내기")
        let cancel = app.buttons["취소"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8) || app.buttons["Cancel"].exists, "파일로 내보내기를 눌러도 저장 창이 뜨지 않는다")
        if cancel.exists { cancel.tap() } else { app.buttons["Cancel"].firstMatch.tap() }
        sleep(2)
        XCTAssertTrue(app.staticTexts["이 기기의 백업"].waitForExistence(timeout: 5), "저장 창을 닫은 뒤 백업 화면으로 돌아오지 않는다")
    }

    func testCompassScreenButtons() {
        let app = QA.launch(self)
        QA.fresh(app)
        _ = QA.createGroup(app)
        // 방향 나누기 끄기 → 켜기
        let on = app.buttons["방향 나누기 켜짐"].firstMatch
        XCTAssertTrue(on.waitForExistence(timeout: 5))
        on.tap(); sleep(3)
        QA.dump(app, "share-off", in: self)
        for l in ["끄기", "멈추기", "방향 나누기 끄기"] where app.buttons[l].exists { app.buttons[l].firstMatch.tap(); sleep(2); break }
        let off = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '방향 나누기' AND NOT (label CONTAINS '켜짐')")).firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 8), "방향 나누기를 눌렀는데 꺼지지 않는다")
        QA.relaunch(app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '방향 나누기' AND NOT (label CONTAINS '켜짐')")).firstMatch.waitForExistence(timeout: 8),
                      "방향 나누기 끔이 다시 켠 뒤 남지 않는다")
        off.tap(); sleep(3)
        XCTAssertTrue(app.buttons["방향 나누기 켜짐"].waitForExistence(timeout: 8), "방향 나누기를 다시 켤 수 없다")
        // 알림 켜기 안내(있으면): 누르면 권한 창 또는 설정 안내
        let bell = app.buttons.matching(NSPredicate(format: "label ENDSWITH '켜기'")).firstMatch
        if bell.exists {
            bell.tap(); sleep(2); app.tap(); sleep(2)
            alive(app, "알림 켜기")
        }
        QA.fresh(app)
    }
}
