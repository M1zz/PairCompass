import CoreLocation
import XCTest
@testable import PairCompass

final class GeoTests: XCTestCase {

    func testFineGridIsNotMistakenForCoarse() {
        let raw = CLLocationCoordinate2D(latitude: 37.54321, longitude: 127.05678)
        XCTAssertTrue(Geo.isCoarse(Geo.blurred(raw)))
        XCTAssertFalse(Geo.isCoarse(Geo.blurred(raw, precise: true)))
        XCTAssertLessThan(Geo.distance(from: raw, to: Geo.blurred(raw, precise: true)), 25)
    }
}
