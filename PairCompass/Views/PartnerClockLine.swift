import CoreLocation
import SwiftUI

/// "It's 3:20 PM there" under the distance. Only there when their clock differs from mine.
struct PartnerClockLine: View {
    let coordinate: CLLocationCoordinate2D
    @State private var zone: TimeZone?

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let zone, let time = PartnerClock.text(at: context.date, there: zone) {
                Text("그곳은 지금 \(time)", comment: "Compass: the local time where the other person is. %@ = time")
                    .font(.body)
                    .monospacedDigit()
            }
        }
        .task(id: TimeZoneLookup.cell(coordinate)) {
            zone = await TimeZoneLookup.shared.zone(at: coordinate)
        }
    }
}
