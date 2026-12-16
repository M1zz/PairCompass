import XCTest

/// 저장: 바꾼 것이 앱을 강제로 끄고 다시 켠 뒤에도 남는가(한국어 고정).
final class QAPersistTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func value(_ f: XCUIElement) -> String { (f.value as? String) ?? "" }

    func testMyNameAndGroupNameSurviveRelaunch() {
        let app = QA.launch(self)
        QA.fresh(app)
        _ = QA.createGroup(app)
        QA.tab(app, "그룹")
        let me = app.textFields["이름"].firstMatch
        XCTAssertTrue(me.waitForExistence(timeout: 5))
        me.tap(); me.typeText("QA Tester\n"); sleep(1)
        let g = app.textFields["그룹 이름"].firstMatch
        XCTAssertTrue(QA.scrollTo(app, g))
        g.tap(); g.typeText("QA Room\n"); sleep(3)

        QA.relaunch(app)
        QA.tab(app, "그룹")
        QA.dump(app, "names-after", in: self)
        XCTAssertEqual(value(app.textFields["이름"].firstMatch), "QA Tester", "내 이름이 다시 켠 뒤 사라졌다")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'QA Room'")).firstMatch.exists
                      || value(app.textFields["그룹 이름"].firstMatch) == "QA Room", "그룹 이름이 다시 켠 뒤 사라졌다")
        XCTAssertTrue(QA.scrollTo(app, app.staticTexts["QA Tester"].firstMatch), "멤버 목록의 내 이름이 바뀌지 않았다")
        QA.fresh(app)
    }

    func testNewCodeSurvivesRelaunch() {
        let app = QA.launch(self)
        QA.fresh(app)
        let old = QA.createGroup(app)
        QA.tab(app, "그룹")
        let regen = app.buttons["코드 새로 만들기"].firstMatch
        XCTAssertTrue(QA.scrollTo(app, regen))
        regen.tap()
        sleep(8)
        let codes = app.staticTexts.matching(QA.codePredicate).allElementsBoundByIndex.map(\.label)
        let fresh = codes.first { $0 != old }
        XCTAssertNotNil(fresh, "코드 새로 만들기를 눌렀는데 코드가 그대로다 (\(codes))")
        XCTAssertFalse(codes.contains(old), "옛 코드가 화면에 남아 있다")
        QA.relaunch(app)
        QA.tab(app, "그룹")
        XCTAssertTrue(app.staticTexts[fresh ?? "-"].firstMatch.waitForExistence(timeout: 10), "다시 켠 뒤 새 코드가 아니다")
        QA.fresh(app)
    }

    func testScreenColorSurvivesRelaunch() {
        let app = QA.launch(self)
        QA.fresh(app)
        _ = QA.createGroup(app)
        QA.tab(app, "그룹")
        let color = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '화면 색'")).firstMatch
        XCTAssertTrue(QA.scrollTo(app, color))
        color.tap(); sleep(1)
        app.buttons["두 색이 만나기"].firstMatch.tap(); sleep(2)
        XCTAssertTrue(app.buttons["화면 색, 두 색이 만나기"].exists, "고른 화면 색이 바로 보이지 않는다")
        QA.relaunch(app)
        QA.tab(app, "그룹")
        let after = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '화면 색'")).firstMatch
        QA.scrollTo(app, after)
        XCTAssertEqual(after.label, "화면 색, 두 색이 만나기", "화면 색이 다시 켠 뒤 돌아갔다")
        after.tap(); sleep(1)
        app.buttons["적용하지 않음"].firstMatch.tap(); sleep(1)
        QA.fresh(app)
    }

    /// Pro: 여러 그룹에 들어가기 — 두 번째 그룹을 만들면 둘 다 남고, 다시 켜도 둘 다 있다.
    func testSecondGroupSurvivesRelaunch() {
        let app = QA.launch(self)
        QA.fresh(app)
        let first = QA.createGroup(app)
        QA.tab(app, "그룹")
        app.buttons["그룹 더하기"].firstMatch.tap(); sleep(1)
        app.buttons["새 그룹 만들기"].firstMatch.tap()
        sleep(8)
        QA.tab(app, "그룹")
        QA.dump(app, "twogroups", in: self)
        let rows = app.buttons.matching(NSPredicate(format: "label MATCHES '^[A-Z0-9]{4}-[A-Z0-9]{4}, .*'")).allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(rows.count, 2, "그룹이 두 개가 아니다: \(rows)")
        XCTAssertTrue(rows.contains { $0.hasPrefix(first) }, "첫 그룹이 사라졌다")
        QA.relaunch(app)
        QA.tab(app, "그룹")
        let after = app.buttons.matching(NSPredicate(format: "label MATCHES '^[A-Z0-9]{4}-[A-Z0-9]{4}, .*'")).allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(Set(after), Set(rows), "다시 켠 뒤 그룹 목록이 달라졌다")
        QA.fresh(app)
    }
}
