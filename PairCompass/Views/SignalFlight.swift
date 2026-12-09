import SwiftUI

/// A tap travelling between two people who face each other: out along my
/// arrow when I send it, in from their direction when theirs arrives.
struct SignalFlight: Identifiable, Equatable {
    let id = UUID()
    var color: Color
    /// Screen degrees clockwise from the top — where they are.
    var angle: Double
    var inbound: Bool

    /// How long the light takes to cross; the arrival is felt at the end.
    static let travel: Double = 0.7
}

/// Laid over the dial; draws every flight still in the air.
struct SignalFlightsLayer: View {
    let flights: [SignalFlight]

    var body: some View {
        GeometryReader { proxy in
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let reach = max(proxy.size.width, proxy.size.height) * 0.8
            ZStack {
                ForEach(flights) { flight in
                    SignalFlightView(flight: flight, center: center, reach: reach)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

private struct SignalFlightView: View {
    let flight: SignalFlight
    let center: CGPoint
    let reach: CGFloat

    @State private var progress: CGFloat = 0
    @State private var ripples = false

    var body: some View {
        let from = flight.inbound ? reach : 0
        let to = flight.inbound ? 0 : reach
        let distance = from + (to - from) * progress
        let radians = flight.angle * .pi / 180

        ZStack {
            if ripples {
                Ripple(color: flight.color).position(center)
            }
            Circle()
                .fill(flight.color)
                .frame(width: 26, height: 26)
                .overlay(Circle().fill(.white).frame(width: 10, height: 10))
                .shadow(color: flight.color, radius: 12)
                .shadow(color: flight.color.opacity(0.6), radius: 28)
                .position(x: center.x + sin(radians) * distance,
                          y: center.y - cos(radians) * distance)
                .opacity(flight.inbound ? (ripples ? 0 : 1) : 1 - progress * 0.8)
        }
        .onAppear {
            // Mine leaves with a ring; theirs lands with one.
            if !flight.inbound { ripples = true }
            withAnimation(flight.inbound ? .easeIn(duration: SignalFlight.travel)
                                         : .easeOut(duration: SignalFlight.travel)) {
                progress = 1
            }
            if flight.inbound {
                DispatchQueue.main.asyncAfter(deadline: .now() + SignalFlight.travel) {
                    withAnimation(.easeOut(duration: 0.2)) { ripples = true }
                }
            }
        }
    }
}

private struct Ripple: View {
    let color: Color
    @State private var grown = false

    var body: some View {
        ZStack {
            Circle().stroke(color, lineWidth: 5)
                .frame(width: 70, height: 70)
                .scaleEffect(grown ? 4.5 : 0.3)
                .opacity(grown ? 0 : 0.9)
            Circle().stroke(color.opacity(0.6), lineWidth: 3)
                .frame(width: 70, height: 70)
                .scaleEffect(grown ? 3 : 0.2)
                .opacity(grown ? 0 : 0.8)
        }
        .onAppear { withAnimation(.easeOut(duration: 0.9)) { grown = true } }
    }
}
