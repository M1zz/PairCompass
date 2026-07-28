import SwiftUI

/// Pure presentation. Takes already-smoothed angles:
///  - `dialRotation` : how far to spin the bezel (usually -heading)
///  - `needles`      : one arrow per group member, screen-relative
struct CompassDial: View {

    /// One member's arrow. The colour is the group seat colour, so the same
    /// person is the same colour on everybody's phone.
    struct Needle: Identifiable {
        var id: Int
        var rotation: Double
        var color: Color
        var isFocused: Bool
        var isStale: Bool
        var isPrecise: Bool
        var label: String?
    }

    var dialRotation: Double
    var needles: [Needle]
    var isAligned: Bool

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)

            ZStack {
                bezel(size: size)
                    .rotationEffect(.degrees(dialRotation))

                if needles.isEmpty {
                    Image(systemName: "questionmark")
                        .font(.system(size: size * 0.12, weight: .semibold))
                        .foregroundStyle(.secondary)
                } else {
                    // Unfocused arrows first so the focused one sits on top.
                    ForEach(needles.sorted { !$0.isFocused && $1.isFocused }) { needle in
                        self.needle(needle, size: size)
                            .rotationEffect(.degrees(needle.rotation))
                    }
                }

                topMarker(size: size)
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    // MARK: - Pieces

    private func bezel(size: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(colors: [Color.white.opacity(0.07), Color.white.opacity(0.01)],
                                   center: .center,
                                   startRadius: 0,
                                   endRadius: size / 2)
                )

            Circle()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)

            // Tick marks every 5 degrees, taller ones at the cardinals.
            ForEach(0..<72, id: \.self) { index in
                let isCardinal = index % 18 == 0
                let isMajor = index % 6 == 0
                Capsule()
                    .fill(Color.white.opacity(isCardinal ? 0.9 : (isMajor ? 0.45 : 0.18)))
                    .frame(width: isCardinal ? 3 : 1.5,
                           height: size * (isCardinal ? 0.055 : (isMajor ? 0.04 : 0.025)))
                    .offset(y: -size * 0.42)
                    .rotationEffect(.degrees(Double(index) * 5))
            }

            ForEach(Array(["북", "동", "남", "서"].enumerated()), id: \.offset) { item in
                Text(item.element)
                    .font(.system(size: size * 0.075, weight: .bold, design: .rounded))
                    .foregroundStyle(item.offset == 0 ? Color.red.opacity(0.9) : Color.white.opacity(0.7))
                    .offset(y: -size * 0.335)
                    .rotationEffect(.degrees(Double(item.offset) * 90))
            }
        }
    }

    private func needle(_ needle: Needle, size: CGFloat) -> some View {
        let color = needle.isStale ? Color.gray : needle.color
        let scale = needle.isFocused ? 1.0 : 0.62
        let glow = needle.isFocused && isAligned ? 18.0 : 7.0

        return VStack(spacing: 0) {
            ZStack {
                Image(systemName: "location.north.fill")
                    .font(.system(size: size * 0.16 * scale, weight: .black))
                    .foregroundStyle(color)
                    .shadow(color: color.opacity(needle.isFocused ? 0.55 : 0.3), radius: glow)

                // A ring marks an arrow that UWB is driving rather than GPS.
                if needle.isPrecise {
                    Circle()
                        .strokeBorder(color.opacity(0.9), lineWidth: size * 0.006)
                        .frame(width: size * 0.19 * scale, height: size * 0.19 * scale)
                }
            }

            if let label = needle.label {
                Text(label)
                    .font(.system(size: size * 0.045, weight: .semibold, design: .rounded))
                    .foregroundStyle(color.opacity(needle.isFocused ? 1 : 0.75))
                    // The arrow column is narrow; without this the label truncates.
                    .fixedSize()
                    .rotationEffect(.degrees(-needle.rotation))
                    .padding(.top, size * 0.008)
            }

            Capsule()
                .fill(
                    LinearGradient(colors: [color.opacity(0.85), color.opacity(0.03)],
                                   startPoint: .top,
                                   endPoint: .bottom)
                )
                .frame(width: size * 0.018 * scale, height: size * 0.18 * scale)

            Spacer(minLength: 0)
        }
        .frame(height: size * (needle.isFocused ? 0.86 : 0.7))
        .opacity(needle.isStale ? 0.5 : 1)
    }

    private func topMarker(size: CGFloat) -> some View {
        Triangle()
            .fill(Color.white.opacity(0.85))
            .frame(width: size * 0.045, height: size * 0.035)
            .offset(y: -size * 0.5 - size * 0.03)
    }
}

struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

#Preview {
    CompassDial(
        dialRotation: -30,
        needles: [
            .init(id: 2, rotation: 65, color: GroupSlot.color(for: 2),
                  isFocused: true, isStale: false, isPrecise: false, label: "220m"),
            .init(id: 3, rotation: 190, color: GroupSlot.color(for: 3),
                  isFocused: false, isStale: false, isPrecise: true, label: "8m"),
            .init(id: 4, rotation: 300, color: GroupSlot.color(for: 4),
                  isFocused: false, isStale: true, isPrecise: false, label: "1.2km"),
        ],
        isAligned: false
    )
    .padding(40)
    .background(Color.black)
}
