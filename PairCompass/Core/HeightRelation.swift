import Foundation

/// How far above or below me somebody is, and how much to trust it.
///
/// GPS altitude is useless for this — its vertical error is 10 to 50 m and it
/// barely works indoors at all. The barometer is the opposite: it resolves
/// centimetres, but every sensor carries its own fixed offset, so two phones
/// can disagree by a metre or ten while sitting on the same table.
///
/// The offset is constant, though, so it cancels the moment the two phones are
/// known to be at the same height — which is exactly what a close-range fix
/// tells us. `AppModel` records that difference once you are next to each other
/// and subtracts it from then on.
struct HeightRelation: Equatable {

    /// Metres. Positive means they are above me.
    var meters: Double
    /// True once the two barometers have been compared while standing together.
    var isCalibrated: Bool

    /// Shopping malls and department stores run 3.5 to 4.5 m per floor.
    static let assumedFloorHeight: Double = 3.7

    /// Below this we call it the same floor. Wider before calibration, because
    /// an uncorrected sensor offset can be several metres on its own.
    private var sameFloorBand: Double { isCalibrated ? 2.0 : 5.0 }

    var isSameLevel: Bool { abs(meters) < sameFloorBand }

    /// Rounded floor count, signed. Zero means the same floor.
    var floors: Int {
        guard !isSameLevel else { return 0 }
        return Int((meters / Self.assumedFloorHeight).rounded())
    }

    var label: String {
        guard !isSameLevel else { return "같은 층" }
        let count = abs(floors)
        guard count > 0 else {
            return meters > 0 ? "조금 위" : "조금 아래"
        }
        return meters > 0 ? "\(count)개 층 위" : "\(count)개 층 아래"
    }

    /// The raw number, so the user can judge it themselves.
    var detail: String {
        let height = String(format: "%.1f", abs(meters))
        let direction = meters > 0 ? "위" : "아래"
        let base = isSameLevel
            ? "높이 차이 \(height)m"
            : "\(height)m \(direction)"
        return isCalibrated ? base : "\(base) · 보정 전"
    }

    var symbolName: String {
        if isSameLevel { return "equal.circle" }
        return meters > 0 ? "arrow.up.to.line" : "arrow.down.to.line"
    }
}

// MARK: - Barometry

enum Barometry {

    /// RT/gM at 15 °C — the scale height that turns a pressure ratio into metres.
    /// Near sea level this works out at roughly 8.3 m per hectopascal.
    static let scaleHeight: Double = 8_434.5

    /// Height of `theirs` above `mine`, from two simultaneous pressure readings
    /// in kilopascals. Weather moves both phones together, so it cancels — which
    /// is why the readings have to be from about the same moment.
    static func heightDifference(minePressure mine: Double,
                                 theirPressure theirs: Double) -> Double {
        guard mine > 0, theirs > 0 else { return 0 }
        return scaleHeight * log(mine / theirs)
    }

    /// The pressure a phone would read `meters` above a reference pressure.
    /// Only used to fabricate demo members on other floors.
    static func pressure(at meters: Double, base: Double = 101.325) -> Double {
        base * exp(-meters / scaleHeight)
    }
}
