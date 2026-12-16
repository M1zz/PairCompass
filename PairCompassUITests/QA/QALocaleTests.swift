import XCTest

/// 다국어: 언어마다 주요 화면을 돌며 화면 계층과 스크린샷을 남기고, 다른 언어 글자 · 키 노출을 잡는다.
/// 문구가 아니라 자리(탭 순서) · 종류로 찾는다.
final class QALocaleTests: XCTestCase {
    private let hangul = try! NSRegularExpression(pattern: "[가-힣]")
    private let rawKey = try! NSRegularExpression(pattern: "^[a-z]+([._][a-zA-Z0-9]+){1,}$")

    private func texts(_ app: XCUIApplication) -> [String] {
        let q = app.descendants(matching: .any).matching(NSPredicate(format: "elementType == %d OR elementType == %d OR elementType == %d",
            XCUIElement.ElementType.staticText.rawValue, XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.textField.rawValue))
        return q.allElementsBoundByIndex.compactMap { el in
            guard el.exists else { return nil }
            let l = el.label
            let p = el.placeholderValue ?? ""
            return [l, p].filter { !$0.isEmpty }.joined(separator: " | ")
        }
    }

    private func check(_ app: XCUIApplication, _ lang: String, _ screen: String, _ bad: inout [String]) {
        sleep(2)
        QA.dump(app, "\(lang)-\(screen)", in: self)
        for t in texts(app) {
            let r = NSRange(t.startIndex..., in: t)
            if lang != "ko", hangul.firstMatch(in: t, range: r) != nil { bad.append("[\(screen)] 한글: \(t)") }
            for part in t.components(separatedBy: " | ") {
                let pr = NSRange(part.startIndex..., in: part)
                if rawKey.firstMatch(in: part, range: pr) != nil { bad.append("[\(screen)] 키 노출: \(part)") }
            }
        }
    }

    private func tabs(_ app: XCUIApplication) -> (XCUIElement, XCUIElement) {
        // 아래 탭 두 개: 왼쪽 마주보기, 오른쪽 그룹 (y 가 가장 아래인 버튼 둘)
        let all = app.buttons.allElementsBoundByIndex.filter { $0.exists && $0.frame.minY > 800 && $0.frame.height < 70 }
        let sorted = all.sorted { $0.frame.minX < $1.frame.minX }
        return (sorted.first!, sorted.last!)
    }

    private func tour(lang: String) {
        // 한국어 도우미로 먼저 처음 상태로 비운다
        let ko = QA.launch(self)
        QA.fresh(ko)
        ko.terminate()
        let app = QA.launch(self, lang: lang)
        var bad: [String] = []
        var (compass, group) = tabs(app)
        // 처음 상태로: 그룹 탭에서 나가기(빨간 줄 = 목록의 두 번째 파괴 버튼)는 문구 없이 찾기 어려워 한국어 도우미로 먼저 비운다
        check(app, lang, "start", &bad)
        group.tap(); check(app, lang, "group-empty", &bad)
        app.swipeUp(); check(app, lang, "group-empty-2", &bad)
        app.swipeUp(); check(app, lang, "group-empty-3", &bad)
        compass.tap(); sleep(1)
        // 첫 화면의 큰 버튼 중 첫째 = 새로 시작하기
        let big = app.buttons.allElementsBoundByIndex.filter { $0.exists && $0.frame.width > 300 && $0.frame.height > 45 }
            .sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertGreaterThanOrEqual(big.count, 2, "\(lang): 첫 화면 큰 버튼이 없다")
        big.first?.tap()
        let code = app.staticTexts.matching(QA.codePredicate).firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 30), "\(lang): 그룹을 만들지 못했다")
        check(app, lang, "waiting", &bad)
        (compass, group) = tabs(app)
        group.tap(); check(app, lang, "group", &bad)
        app.swipeUp(); check(app, lang, "group-2", &bad)
        app.swipeUp(); check(app, lang, "group-3", &bad)
        app.swipeUp(); check(app, lang, "group-4", &bad)
        // 그룹 화면의 하위 화면: 함께 마주본 날 · 나를 바라본 기록 · 백업 · Siri (자리: 화살표 줄을 위에서부터)
        for (i, name) in ["sub1", "sub2", "sub3"].enumerated() {
            group.tap(); sleep(1)
            for _ in 0..<5 { app.swipeUp() }
            let rows = app.buttons.allElementsBoundByIndex.filter { $0.exists && $0.isHittable && $0.frame.width > 300 && $0.frame.minY > 120 && $0.frame.maxY < 840 }
                .sorted { $0.frame.minY < $1.frame.minY }
            guard i < rows.count else { break }
            rows[rows.count - 1 - i].tap()
            check(app, lang, name, &bad)
            let back = app.navigationBars.buttons["BackButton"].firstMatch
            if back.exists { back.tap() } else { QA.back(app) }
        }
        // 끝: 한국어로 다시 켜서 비운다
        app.terminate()
        let k2 = QA.launch(self); QA.fresh(k2)
        let attach = XCTAttachment(string: bad.joined(separator: "\n"))
        attach.name = "locale-problems-\(lang)"; attach.lifetime = .keepAlways; add(attach)
        XCTAssertTrue(bad.isEmpty, "\(lang) 번역 문제 \(bad.count)건:\n" + bad.prefix(15).joined(separator: "\n"))
    }

    func testEnglishTour() { tour(lang: "en") }
    func testKoreanTour() { tour(lang: "ko") }
}
