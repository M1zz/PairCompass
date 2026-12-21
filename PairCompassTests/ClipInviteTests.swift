import XCTest
@testable import PairCompass

/// 친구에게 링크로 마주보기 보내기: 링크가 코드 · 자리 · 이름을 그대로 나르고, 이상한 값은 거른다.
final class ClipInviteTests: XCTestCase {

    func testLinkCarriesCodeSlotAndName() throws {
        let sent = try XCTUnwrap(ClipInvite(code: "ABCDEFGH", slot: 2, name: "지훈 & 민아"))
        XCTAssertEqual(sent.url.host, "appclip.apple.com")
        XCTAssertEqual(URLComponents(url: sent.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "p" }?.value, "com.devkoan.PairCompass.Clip")
        XCTAssertEqual(ClipInvite(url: sent.url), sent)
    }

    func testRejectsForeignHostsAndBadCodes() {
        XCTAssertNil(ClipInvite(url: URL(string: "https://example.com/id?c=ABCDEFGH")))
        XCTAssertNil(ClipInvite(url: URL(string: "https://appclip.apple.com/id?p=x")))
        XCTAssertNil(ClipInvite(url: URL(string: "https://appclip.apple.com/id?p=x&c=ABC")))
        // 헷갈리는 글자(0 · O · 1 · I)는 코드에 없다.
        XCTAssertNil(ClipInvite(url: URL(string: "https://appclip.apple.com/id?p=x&c=ABCD0OI1")))
        XCTAssertNil(ClipInvite(url: URL(string: "https://appclip.apple.com/id?p=x&c=ABCD-EFG")))
    }

    func testDropsOddSlotAndCleansName() throws {
        let long = String(repeating: "가", count: 200)
        let odd = try XCTUnwrap(ClipInvite(url: URL(string: "https://appclip.apple.com/id?p=x&c=abcdefgh&s=9&n=%E2%80%8B%0A%EC%A7%80%ED%9B%88")))
        XCTAssertEqual(odd.code, "ABCDEFGH")
        XCTAssertNil(odd.slot)
        XCTAssertFalse(odd.name?.contains("\n") ?? true)
        var parts = URLComponents(string: "https://appclip.apple.com/id?p=x&c=ABCDEFGH")!
        parts.queryItems?.append(URLQueryItem(name: "n", value: long))
        XCTAssertNil(ClipInvite(url: parts.url)?.name)
        XCTAssertEqual(ClipInvite(code: "ABCDEFGH", name: long)?.name?.count, ClipInvite.nameLimit)
    }
}
