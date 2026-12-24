import CoreLocation
import SwiftUI

/// "It's 3:20 PM there" under the distance (Pro). Only there when their clock differs from mine;
/// without Pro the same spot asks the question instead, and a tap opens the paywall.
struct PartnerClockLine: View {
    let coordinate: CLLocationCoordinate2D
    /// nil when Pro is open.
    var onLocked: (() -> Void)?
    @State private var zone: TimeZone?

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let zone, let time = PartnerClock.text(at: context.date, there: zone) {
                if let onLocked {
                    Button(action: onLocked) {
                        HStack(spacing: 6) {
                            Text("그곳은 지금 몇 시일까요?")
                            ProBadge()
                        }
                        .font(.body)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("그곳은 지금 \(time)", comment: "Compass: the local time where the other person is. %@ = time")
                        .font(.body)
                        .monospacedDigit()
                }
            }
        }
        .task(id: TimeZoneLookup.cell(coordinate)) {
            zone = await TimeZoneLookup.shared.zone(at: coordinate)
        }
    }
}
