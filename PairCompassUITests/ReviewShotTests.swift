import StoreKitTest
import XCTest

/// App Review images for the in-app products, with the scheme's `Config/PairCompass.storekit`
/// (loaded with `SKTestSession`) standing in for the App Store (products waiting for review are not in the sandbox).
/// Skipped in normal test runs; take them with:
///
///     TEST_RUNNER_REVIEW_SHOTS=1 xcodebuild test -scheme PairCompass -destination 'name=iPhone 18 Pro' \
///       -only-testing:PairCompassUITests/ReviewShotTests
///
/// Writes `docs/screenshots/iap-review/<product ID>.png`; `scripts/asc_iap.py --apply` uploads them.
final class ReviewShotTests: XCTestCase {

    private let products: [(id: String, price: String)] = [
        ("com.devkoan.PairCompass.pro.yearly", "₩12,000"),
        ("com.devkoan.PairCompass.pro", "₩29,000"),
        ("com.devkoan.PairCompass.gift.pro", "₩29,000"),
        ("com.devkoan.PairCompass.tip.small", "₩1,100"),
        ("com.devkoan.PairCompass.tip.medium", "₩3,300"),
        ("com.devkoan.PairCompass.tip.large", "₩5,500"),
    ]

    func testReviewShots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["REVIEW_SHOTS"] == "1", "Only when asked for")
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let session = try SKTestSession(contentsOf: repo.appendingPathComponent("Config/PairCompass.storekit"))
        session.disableDialogs = true
        session.clearTransactions()
        let folder = repo.appendingPathComponent("docs/screenshots/iap-review")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for product in products {
            let app = XCUIApplication()
            app.launchArguments = ["-reviewShot", product.id, "-reviewShotPrice", product.price,
                                   "-proOverride", "lock", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            app.launch()
            sleep(6)
            if product.id.contains(".tip.") {
                // Each tip's image shows that tip chosen (three identical images stall in App Store Connect).
                app.staticTexts[product.price].firstMatch.tap()
                sleep(1)
            }
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try png.write(to: folder.appendingPathComponent("\(product.id).png"))
            app.terminate()
        }
    }
}
