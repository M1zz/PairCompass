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
    }

    var dialRotation: Double
    var needles: [Needle]
    /// I am turned towards the focused member.
    var isAligned: Bool
    /// …and they are turned towards me. The whole dial lights up.
    var isMutual: Bool = false
    var mutualColor: Color = .orange
    /// Counts heartbeats while facing each other. Every change makes the dial
    /// throb once and send a ring outward.
    var beat: Int = 0
    /// At the promised time they are already waiting: how near I am to them,
    /// 0 far away to 1 arrived. Their figure in the middle comes closer as I turn.
    var waitingApproach: Double?
    /// My back is turned on the focused member. Purely for fun: the dial
    /// tosses its head and sulks.
    var isSulking: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Ripple {
        var scale = 1.0
        var opacity = 0.0
    }

    /// The dial is three concentric rings that must never touch, all as a
    /// fraction of the dial's diameter:
    ///
    ///   .42 ┄ tick marks
    ///   .36 ┄ 북 동 남 서
    ///   .30 ┄ arrows start here and point outward
    ///
    /// Before this the arrows reached .43 and sat straight on top of the
    /// letters, which is why the focused one kept swallowing 남.
    ///
    /// The arrows carry no numbers. Distance is already on the chips above the
    /// dial (every member) and in the big readout below it (the focused one);
    /// a third copy on the needle itself only crossed the arrow it belonged to.
    private enum Ring {
        static let ticks: CGFloat = 0.42
        static let cardinals: CGFloat = 0.36
        static let needleTip: CGFloat = 0.30
        static let unfocusedNeedleTip: CGFloat = 0.255
        /// Tails stop just short of the middle so three of them do not knot up.
        static let hub: CGFloat = 0.02
    }

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)

            ZStack {
                if !reduceMotion {
                    // The moment itself: one burst of light from the middle.
                    Circle()
                        .fill(RadialGradient(colors: [.white, mutualColor, mutualColor.opacity(0)],
                                             center: .center, startRadius: 0, endRadius: size / 2))
                        .keyframeAnimator(initialValue: Ripple(scale: 0.1), trigger: isMutual) { flash, value in
                            flash.scaleEffect(value.scale).opacity(isMutual ? value.opacity : 0)
                        } keyframes: { _ in
                            KeyframeTrack(\.scale) {
                                CubicKeyframe(0.1, duration: 0.01)
                                CubicKeyframe(1.9, duration: 0.9)
                            }
                            KeyframeTrack(\.opacity) {
                                CubicKeyframe(0.85, duration: 0.08)
                                CubicKeyframe(0, duration: 0.82)
                            }
                        }
                        .allowsHitTesting(false)
                }

                if isMutual, !reduceMotion {
                    // Each heartbeat leaves the dial as a ring.
                    Circle()
                        .strokeBorder(mutualColor, lineWidth: size * 0.01)
                        .keyframeAnimator(initialValue: Ripple(), trigger: beat) { ring, value in
                            ring.scaleEffect(value.scale).opacity(value.opacity)
                        } keyframes: { _ in
                            KeyframeTrack(\.scale) {
                                CubicKeyframe(1.0, duration: 0.01)
                                CubicKeyframe(1.4, duration: 0.85)
                            }
                            KeyframeTrack(\.opacity) {
                                CubicKeyframe(0.7, duration: 0.05)
                                CubicKeyframe(0, duration: 0.8)
                            }
                        }
                        .allowsHitTesting(false)
                }

                if isMutual {
                    Circle()
                        .strokeBorder(mutualColor, lineWidth: size * 0.012)
                        .shadow(color: mutualColor.opacity(0.9), radius: size * 0.06)
                        .phaseAnimator([0.55, 1.0]) { ring, glow in
                            ring.opacity(glow)
                        } animation: { _ in .easeInOut(duration: 1.1) }
                        .transition(.opacity)
                }

                bezel(size: size)
                    .rotationEffect(.degrees(dialRotation))

                if let waitingApproach {
                    // Under the arrows: the one who is waiting, far and faint
                    // at first, nearer and clearer with every step of the turn.
                    Image(systemName: waitingApproach > 0.8 ? "figure.wave" : "figure.stand")
                        .font(.system(size: size * 0.3, weight: .medium))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.white.opacity(0.22 + 0.7 * waitingApproach))
                        .scaleEffect(0.2 + 0.8 * waitingApproach)
                        .animation(.easeOut(duration: 0.3), value: waitingApproach)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }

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

                if isSulking {
                    Text(verbatim: "💢")
                        .font(.system(size: size * 0.17))
                        .phaseAnimator([1.0, 1.2]) { mark, scale in
                            mark.scaleEffect(reduceMotion ? 1 : scale)
                        } animation: { _ in .easeInOut(duration: 0.45) }
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                        .accessibilityHidden(true)
                }

                topMarker(size: size)
            }
            .animation(.easeInOut(duration: 0.4), value: waitingApproach != nil)
            .animation(.spring(duration: 0.35, bounce: 0.6), value: isSulking)
            // 흥! One sharp toss of the head as the back turns.
            .keyframeAnimator(initialValue: 0.0, trigger: isSulking) { dial, angle in
                dial.rotationEffect(.degrees(isSulking && !reduceMotion ? angle : 0))
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(-9, duration: 0.07)
                    CubicKeyframe(8, duration: 0.09)
                    CubicKeyframe(-6, duration: 0.09)
                    CubicKeyframe(4, duration: 0.09)
                    SpringKeyframe(0, duration: 0.3)
                }
            }
            .frame(width: size, height: size)
            // Lub-dub: two swells a beat, in step with the haptics.
            .keyframeAnimator(initialValue: 1.0, trigger: reduceMotion ? 0 : beat) { dial, scale in
                dial.scaleEffect(scale)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(1.05, duration: 0.09)
                    CubicKeyframe(1.0, duration: 0.11)
                    CubicKeyframe(1.03, duration: 0.09)
                    CubicKeyframe(1.0, duration: 0.3)
                }
            }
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
                    .offset(y: -size * Ring.ticks)
                    .rotationEffect(.degrees(Double(index) * 5))
            }

            ForEach(Array(Self.cardinals.enumerated()), id: \.offset) { item in
                let placement = Double(item.offset) * 90
                Text(item.element)
                    .font(.system(size: size * 0.062, weight: .bold, design: .rounded))
                    .foregroundStyle(item.offset == 0 ? Color.red.opacity(0.9) : Color.white.opacity(0.7))
                    // Undo both the letter's own placement and the bezel spin,
                    // so it stays upright on screen. Rotating Hangul with the
                    // ring turns 동 into 「애」 and 남 into 「무」 — a Latin
                    // compass rose gets away with this and a Korean one cannot.
                    .rotationEffect(.degrees(-placement - dialRotation))
                    .offset(y: -size * Ring.cardinals)
                    .rotationEffect(.degrees(placement))
            }
        }
    }

    private static var cardinals: [String] {
        [String(localized: "북"), String(localized: "동"), String(localized: "남"), String(localized: "서")]
    }

    /// An old position keeps its seat colour: grey arrows all looked alike and
    /// nobody could tell whose they were. It is drawn hollow and a little dim
    /// instead, so "old" still reads at a glance.
    private func needle(_ needle: Needle, size: CGFloat) -> some View {
        let color = needle.color
        let scale = needle.isFocused ? 1.0 : 0.62
        let glow = needle.isFocused && isAligned ? 18.0 : 7.0
        let tip = needle.isFocused ? Ring.needleTip : Ring.unfocusedNeedleTip
        let head = 0.155 * scale
        let tail = max(tip - head - Ring.hub, 0.04)

        return VStack(spacing: 0) {
            Image(systemName: needle.isStale ? "location.north" : "location.north.fill")
                .font(.system(size: size * head, weight: .black))
                .foregroundStyle(color)
                .shadow(color: color.opacity(needle.isStale ? 0 : (needle.isFocused ? 0.55 : 0.3)), radius: glow)

            Capsule()
                .fill(
                    LinearGradient(colors: [color.opacity(needle.isStale ? 0.5 : 0.85), color.opacity(0.03)],
                                   startPoint: .top,
                                   endPoint: .bottom)
                )
                .frame(width: size * 0.018 * scale, height: size * tail)

            Spacer(minLength: 0)
        }
        // The frame is centred, so half its height is where the arrow tip sits.
        .frame(height: size * tip * 2)
        .opacity(needle.isStale ? 0.75 : 1)
    }

    private func topMarker(size: CGFloat) -> some View {
        Triangle()
            .fill(Color.white.opacity(0.85))
            .frame(width: size * 0.04, height: size * 0.03)
            // Just clear of the rim. Any further out and it crowds the member
            // chips sitting above the dial.
            .offset(y: -size * 0.5 - size * 0.018)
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
                  isFocused: true, isStale: false),
            .init(id: 4, rotation: 180, color: GroupSlot.color(for: 4),
                  isFocused: false, isStale: true),
        ],
        isAligned: true,
        isMutual: true,
        mutualColor: GroupSlot.color(for: 2)
    )
    .padding(40)
    .background(Color.black)
}
