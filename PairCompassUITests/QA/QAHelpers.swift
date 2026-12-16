import XCTest

/// QA 공용: 언어를 고정해 앱을 켜고, 화면 계층과 스크린샷을 남긴다.
enum QA {
    static let outDir: URL = {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("qa-out")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func app(lang: String = "ko", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let locale = lang == "ko" ? "ko_KR" : "en_US"
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", locale] + extra
        return app
    }

    /// 화면 계층을 첨부로 남긴다(xcresult 에서 꺼내 본다).
    static func dump(_ app: XCUIApplication, _ name: String, in test: XCTestCase) {
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "tree-\(name)"
        tree.lifetime = .keepAlways
        test.add(tree)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "shot-\(name)"
        shot.lifetime = .keepAlways
        test.add(shot)
    }

    /// 시스템 권한 창이 뜨면 허용 쪽을 누른다.
    static func allowAlerts(_ test: XCTestCase) {
        test.addUIInterruptionMonitor(withDescription: "권한") { alert in
            for label in ["Allow While Using App", "앱을 사용하는 동안 허용", "Allow", "허용", "OK", "확인"] {
                let b = alert.buttons[label]
                if b.exists { b.tap(); return true }
            }
            return false
        }
    }
}

extension QA {
    /// 열린 화면을 닫고 돌아간다: 취소 · 닫기 · 뒤로 · 아래로 쓸기 순.
    static func back(_ app: XCUIApplication) {
        for l in ["취소", "Cancel", "닫기", "Close", "완료", "Done"] {
            let b = app.buttons[l].firstMatch
            if b.exists && b.isHittable { b.tap(); sleep(1); return }
        }
        let nav = app.navigationBars.buttons.element(boundBy: 0)
        if nav.exists && nav.isHittable && nav.label != "" && app.navigationBars.count > 0 && nav.frame.minX < 60 {
            nav.tap(); sleep(1); return
        }
        app.swipeDown(velocity: .fast); sleep(1)
    }
}

// MARK: - 앱 조작 도우미 (한국어 화면 기준)
extension QA {
    static let codePredicate = NSPredicate(format: "label MATCHES '^[A-Z0-9]{4}-[A-Z0-9]{4}$'")

    static func tab(_ app: XCUIApplication, _ name: String) {
        let b = app.buttons[name].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 10), "탭 \(name) 없음")
        b.tap(); sleep(1)
    }

    /// 화면에 보일 때까지 위로 쓸어 올린다.
    @discardableResult
    static func scrollTo(_ app: XCUIApplication, _ el: XCUIElement, max: Int = 8) -> Bool {
        var n = 0
        while !(el.exists && el.isHittable) && n < max { app.swipeUp(); n += 1 }
        if !(el.exists && el.isHittable) {
            n = 0
            while !(el.exists && el.isHittable) && n < max { app.swipeDown(); n += 1 }
        }
        return el.exists && el.isHittable
    }

    /// 들어간 그룹을 모두 나가 처음 상태로 만든다.
    static func fresh(_ app: XCUIApplication) {
        tab(app, "그룹")
        let endTrial = app.buttons["체험 끝내기"].firstMatch
        if scrollTo(app, endTrial, max: 3) {
            endTrial.tap(); sleep(2)
            for l in ["끝내기", "체험 끝내기"] where app.alerts.buttons[l].exists || app.sheets.buttons[l].exists {
                app.buttons[l].firstMatch.tap(); sleep(2)
            }
        }
        for _ in 0..<5 {
            let leave = app.buttons["그룹 나가기"].firstMatch
            guard scrollTo(app, leave) else { break }
            leave.tap(); sleep(1)
            let ok = app.buttons["나가기"].firstMatch
            if ok.waitForExistence(timeout: 5) { ok.tap() }
            sleep(4)
        }
        tab(app, "마주보기")
    }

    /// 첫 화면에서 새 그룹을 만들고 코드를 돌려준다.
    static func createGroup(_ app: XCUIApplication) -> String {
        tab(app, "마주보기")
        let start = app.buttons["새로 시작하기"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10), "첫 화면에 새로 시작하기가 없다")
        start.tap()
        let code = app.staticTexts.matching(codePredicate).firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 30), "그룹 코드가 나타나지 않았다")
        return code.label
    }

    static func launch(_ test: XCTestCase, lang: String = "ko", extra: [String] = []) -> XCUIApplication {
        allowAlerts(test)
        let app = QA.app(lang: lang, extra: extra)
        app.launch()
        sleep(3)
        app.tap() // 권한 창이 있으면 모니터가 처리한다
        sleep(1)
        return app
    }

    static func relaunch(_ app: XCUIApplication) {
        app.terminate()
        sleep(2)
        app.launch()
        sleep(4)
    }
}
