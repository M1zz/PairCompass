import SwiftUI

/// A tap travelling between two people: out along my arrow and off into the
/// distance when I send it, in from far away in their direction when theirs
/// arrives.
struct SignalFlight: Identifiable, Equatable {
    let id = UUID()
    var color: Color
    /// Screen degrees clockwise from the top — where they are.
    var angle: Double
    var inbound: Bool
    let start = Date()
    /// Set when it meets one coming the other way: it stops there and pops.
    var endsAt: Date?

    /// How long the light takes to cross; the arrival is felt at the end.
    static let travel: Double = 1.15
    /// How long a flight stays on screen, landing ripple included.
    static let lifetime: Double = travel + 1

    /// How far along the way it is, 0 at me and 1 at the far end of the world.
    /// Mine speeds up as it leaves; theirs slows down as it reaches me.
    func distance(at date: Date) -> Double {
        let t = min(max(date.timeIntervalSince(start) / Self.travel, 0), 1)
        return inbound ? pow(1 - t, 2.2) : pow(t, 1.7)
    }

    func isFlying(at date: Date) -> Bool {
        let t = date.timeIntervalSince(start) / Self.travel
        return t > 0 && t < 1 && (endsAt.map { date < $0 } ?? true)
    }

    /// Where and when a light going out and one coming in cross, if they do.
    static func meeting(_ a: SignalFlight, _ b: SignalFlight) -> (date: Date, distance: Double)? {
        guard a.inbound != b.inbound else { return nil }
        let out = a.inbound ? b : a
        let incoming = a.inbound ? a : b
        let now = Date()
        for step in 1...Int(travel * 120) {
            let date = now.addingTimeInterval(Double(step) / 120)
            guard out.isFlying(at: date) || incoming.isFlying(at: date) else { continue }
            guard out.isFlying(at: date), incoming.isFlying(at: date) else { return nil }
            let d = incoming.distance(at: date)
            if out.distance(at: date) >= d { return (date, d) }
        }
        return nil
    }
}

/// Two signals that met halfway: a little burst of hearts and sparkles in
/// both colours.
struct SignalPop: Identifiable {
    struct Bit {
        var angle: Double
        var speed: Double
        var size: Double
        var color: Color
        var symbol: String
    }

    let id = UUID()
    var start: Date
    var angle: Double
    var distance: Double
    var bits: [Bit]

    static let lifetime: Double = 1.1

    init(start: Date, angle: Double, distance: Double, colors: [Color]) {
        self.start = start
        self.angle = angle
        self.distance = distance
        let symbols = ["heart.fill", "heart.fill", "sparkle", "circle.fill"]
        bits = (0..<14).map { index in
            Bit(angle: Double(index) / 14 * 2 * .pi + .random(in: -0.2...0.2),
                speed: .random(in: 55...120),
                size: .random(in: 11...20),
                color: index.isMultiple(of: 5) ? .white : colors[index % colors.count],
                symbol: symbols[index % symbols.count])
        }
    }
}

/// Laid over the dial; draws every flight still in the air. Not clipped: the
/// light leaves past the edge of the screen and comes in from beyond it.
struct SignalFlightsLayer: View {
    let flights: [SignalFlight]
    var pops: [SignalPop] = []

    var body: some View {
        GeometryReader { proxy in
            // Far enough to be off screen in every direction. A canvas only
            // draws inside itself, so it is made that big around the dial.
            let reach = max(proxy.size.width, proxy.size.height) * 1.5
            let side = reach * 2 + 80
            TimelineView(.animation(paused: flights.isEmpty && pops.isEmpty)) { timeline in
                Canvas { context, _ in
                    let center = CGPoint(x: side / 2, y: side / 2)
                    for flight in flights {
                        draw(flight, at: timeline.date, center: center, reach: reach, in: &context)
                    }
                    for pop in pops {
                        draw(pop, at: timeline.date, center: center, reach: reach, in: &context)
                    }
                }
            }
            .frame(width: side, height: side)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .allowsHitTesting(false)
    }

    private func point(angle: Double, distance: Double, center: CGPoint, reach: CGFloat) -> CGPoint {
        let radians = angle * .pi / 180
        return CGPoint(x: center.x + sin(radians) * reach * distance,
                       y: center.y - cos(radians) * reach * distance)
    }

    private func draw(_ flight: SignalFlight, at now: Date, center: CGPoint, reach: CGFloat,
                      in context: inout GraphicsContext) {
        // Popped halfway: nothing of it is left to draw, not even a landing.
        if let endsAt = flight.endsAt, now >= endsAt { return }

        let elapsed = now.timeIntervalSince(flight.start)
        let t = elapsed / SignalFlight.travel
        /// Far away is small: the light shrinks as it leaves and grows as it comes.
        func size(_ d: Double) -> CGFloat { CGFloat(30 * (1.15 - d * 0.95)) }

        // The ring where it leaves me or lands on me.
        let ringT = flight.inbound ? elapsed - SignalFlight.travel : elapsed
        if ringT > 0, ringT < 1, flight.endsAt == nil || !flight.inbound {
            for (delay, width) in [(0.0, 5.0), (0.15, 3.0)] {
                let p = max(ringT - delay, 0) / (1 - delay)
                guard p > 0 else { continue }
                let radius = 30 + 170 * (1 - pow(1 - p, 3))
                let ring = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                  width: radius * 2, height: radius * 2))
                context.stroke(ring, with: .color(flight.color.opacity(0.9 * (1 - p))), lineWidth: width)
            }
        }

        guard t < 1 else { return }

        // A tail of fading copies a little behind the head.
        for step in stride(from: 6, through: 1, by: -1) {
            let lagged = now.addingTimeInterval(-Double(step) * 0.035 * SignalFlight.travel)
            guard lagged > flight.start else { continue }
            let d = flight.distance(at: lagged)
            let s = size(d) * (1 - CGFloat(step) * 0.1)
            let p = point(angle: flight.angle, distance: d, center: center, reach: reach)
            context.fill(Path(ellipseIn: CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)),
                         with: .color(flight.color.opacity(0.32 - Double(step) * 0.045)))
        }

        let d = flight.distance(at: now)
        let s = size(d)
        let p = point(angle: flight.angle, distance: d, center: center, reach: reach)
        var glow = context
        glow.addFilter(.blur(radius: s * 0.9))
        glow.fill(Path(ellipseIn: CGRect(x: p.x - s, y: p.y - s, width: s * 2, height: s * 2)),
                  with: .color(flight.color.opacity(0.75)))
        context.fill(Path(ellipseIn: CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)),
                     with: .color(flight.color))
        let core = s * 0.38
        context.fill(Path(ellipseIn: CGRect(x: p.x - core / 2, y: p.y - core / 2, width: core, height: core)),
                     with: .color(.white))
    }

    private func draw(_ pop: SignalPop, at now: Date, center: CGPoint, reach: CGFloat,
                      in context: inout GraphicsContext) {
        let elapsed = now.timeIntervalSince(pop.start)
        guard elapsed >= 0, elapsed < SignalPop.lifetime else { return }
        let k = elapsed / SignalPop.lifetime
        let origin = point(angle: pop.angle, distance: pop.distance, center: center, reach: reach)

        // A quick white flash where they met.
        if k < 0.3 {
            let f = k / 0.3
            let r = 12 + 50 * f
            var flash = context
            flash.addFilter(.blur(radius: 8))
            flash.fill(Path(ellipseIn: CGRect(x: origin.x - r, y: origin.y - r, width: r * 2, height: r * 2)),
                       with: .color(.white.opacity(0.8 * (1 - f))))
        }

        // Bits spring out, overshoot their size, drift down a little and fade.
        let spread = 1 - pow(1 - k, 3)
        let scale = k < 0.15 ? k / 0.15 * 1.25 : 1.25 - (k - 0.15) / 0.85 * 1.25
        for bit in pop.bits {
            let p = CGPoint(x: origin.x + cos(bit.angle) * bit.speed * spread,
                            y: origin.y + sin(bit.angle) * bit.speed * spread + 40 * k * k)
            let s = bit.size * max(scale, 0)
            guard s > 0.5 else { continue }
            var piece = context
            piece.opacity = 1 - k * k
            piece.draw(Text(Image(systemName: bit.symbol))
                        .font(.system(size: s, weight: .bold))
                        .foregroundColor(bit.color),
                       at: p)
        }
    }
}
