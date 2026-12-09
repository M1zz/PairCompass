#if DEBUG
import LeeoKit
import SwiftUI

/// App Review images for the in-app products (`docs/screenshots/iap-review/`).
///
///     -reviewShot <product ID> -reviewShotPrice '₩29,000' -proOverride lock
///
/// Gifts and tips are drawn with LeeoKit's preview prices so no purchase is needed;
/// Pro products show the paywall they are sold on.
struct ReviewShotView: View {
    let productID: String
    @EnvironmentObject private var pro: LeeoStore

    static var productID: String? { UserDefaults.standard.string(forKey: "reviewShot") }

    private var price: String { UserDefaults.standard.string(forKey: "reviewShotPrice") ?? "₩29,000" }

    var body: some View {
        if productID == ProAccess.giftProductID, let gift = pro.gift {
            NavigationStack {
                LeeoGiftView<PairCompassSpec>(previewPrice: price, gift: gift)
                    .navigationTitle(LeeoGiftText.sendEntry)
                    .navigationBarTitleDisplayMode(.inline)
            }
        } else if ProAccess.tipProductIDs.contains(productID) {
            NavigationStack {
                LeeoTipJarView<PairCompassSpec>(previewPrices: ["₩1,100", "₩3,300", "₩5,500"])
            }
        } else {
            LeeoPaywallView<PairCompassSpec>(leadFeature: ProFeature.lookHistory,
                                             showcases: ProShowcase.all(leading: .lookHistory),
                                             onPurchased: {})
        }
    }
}
#endif
