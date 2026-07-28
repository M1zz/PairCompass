import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The last few metres. GPS is worthless here — a ±10 m fix puts the arrow
/// 40° off when someone is 15 m away — so this screen shows the UWB reading and
/// says plainly when it only has distance and no direction.
struct CloseRangeView: View {

    var member: AppModel.Member
    var onClose: () -> Void

    @Environment(AppModel.self) private var model

    @State private var arrowRotation: Double = 0
    @State private var lastHapticStep: Int = .max

    private var reading: NearbyReading? { member.nearby }

    /// A UWB azimuth only counts while it is fresh; a stale one points nowhere.
    private var uwbAzimuth: Double? {
        guard let reading, reading.isFresh else { return nil }
        return reading.azimuth
    }

    /// The arrow is UWB or nothing. Two people a few metres apart share the
    /// same GPS fix, so a bearing derived from it is noise — an arrow pointing
    /// at the wrong person is worse than no arrow at all.
    private var arrowAngle: Double? { uwbAzimuth }

    private var distanceText: String {
        guard let distance = member.bestDistance else { return "—" }
        return distance < 10
            ? String(format: "%.1f", distance)
            : "\(Int(distance.rounded()))"
    }

    /// 0 (far) ... 1 (touching), used for the background glow.
    private var closeness: Double {
        guard let distance = member.bestDistance else { return 0 }
        return max(0, min(1, 1 - distance / 15))
    }

    var body: some View {
        ZStack {
            background

            VStack(spacing: 28) {
                header

                Spacer(minLength: 0)

                if let angle = arrowAngle {
                    arrow(angle: angle)
                } else {
                    searching
                }

                readout

                Spacer(minLength: 0)

                footer
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
        .onChange(of: arrowAngle) { _, angle in
            guard let angle else { return }
            arrowRotation += Geo.shortestDelta(from: arrowRotation, to: angle)
        }
        .onAppear {
            guard let angle = arrowAngle else { return }
            arrowRotation = angle
        }
        .onChange(of: member.bestDistance) { _, _ in pulseIfCloser() }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack {
            Label(member.isPrecise ? "정밀 위치" : "근거리",
                  systemImage: member.isPrecise ? "dot.radiowaves.left.and.right" : "location.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(member.color)

            Spacer()

            Button("닫기", action: onClose)
                .font(.footnote.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    /// Only ever drawn from a UWB direction, so it can be shown at full
    /// confidence.
    private func arrow(angle: Double) -> some View {
        Image(systemName: "arrow.up")
            .font(.system(size: 150, weight: .black))
            .foregroundStyle(member.color)
            .shadow(color: member.color.opacity(0.6), radius: 24 * closeness + 8)
            .rotationEffect(.degrees(arrowRotation))
            .animation(.easeOut(duration: 0.25), value: arrowRotation)
            .accessibilityLabel("\(member.name)은(는) \(Int(angle.rounded()))도 방향")
    }

    /// No arrow means no arrow: the distance is still true and still useful, so
    /// the screen leans on that instead of drawing a guess.
    private var searching: some View {
        VStack(spacing: 14) {
            Image(systemName: "circle.dotted")
                .font(.system(size: 74, weight: .semibold))
                .foregroundStyle(member.color.opacity(0.8))
                .symbolEffect(.pulse)

            Text(searchingHint)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var searchingHint: String {
        guard model.ranging.isSupported else {
            return member.isBluetoothRanged
                ? "블루투스로 거리만 재고 있어요.\n방향은 알 수 없으니 숫자를 보면서 찾아 주세요."
                : "이 기기로는 방향까지는 알 수 없어요.\n남은 거리를 보면서 찾아 주세요."
        }
        guard member.nearby != nil else {
            return "상대의 정밀 신호를 찾는 중이에요.\n남은 거리를 보면서 찾아 주세요."
        }
        return "거리는 잡았고 방향을 찾는 중이에요.\n휴대폰 위쪽 끝을 상대 쪽으로 향하게 세워 주세요."
    }

    private var readout: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(distanceText)
                    .font(.system(size: 76, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("m")
                    .font(.system(size: 30, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            Text(member.name)
                .font(.title3.weight(.semibold))
                .foregroundStyle(member.color)

            if let height = member.height, !height.isSameLevel {
                floorBanner(height)
            }
        }
    }

    /// Being 8 m apart means nothing if 8 m is straight up. This is the whole
    /// reason the barometer is in here.
    private func floorBanner(_ height: HeightRelation) -> some View {
        VStack(spacing: 3) {
            Label(height.label, systemImage: height.symbolName)
                .font(.headline)
                .foregroundStyle(member.color)
            Text(height.meters > 0
                 ? "올라가야 만날 수 있어요 · \(height.detail)"
                 : "내려가야 만날 수 있어요 · \(height.detail)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(member.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
        .padding(.top, 6)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Text(hint)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            if member.isPrecise, reading?.source == .simulated {
                Label("데모용 가상 신호입니다", systemImage: "wand.and.stars")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if member.isBluetoothRanged {
                Label("블루투스로 잰 대략적인 거리입니다",
                      systemImage: "wave.3.right")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            } else if !member.isPrecise {
                Label("이 거리에서는 GPS 거리도 오차가 큽니다",
                      systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var hint: String {
        // Following the arrow is the wrong advice when the gap is vertical:
        // walking to their spot on this floor gets you nowhere.
        if let height = member.height, !height.isSameLevel {
            let count = abs(height.floors)
            let direction = height.meters > 0 ? "올라간" : "내려간"
            return count > 0
                ? "\(count)개 층 \(direction) 뒤에 화살표를 따라가세요."
                : "높이가 달라요. 계단이나 에스컬레이터를 먼저 찾으세요."
        }
        guard let distance = member.bestDistance else { return "신호를 기다리는 중" }
        if distance < 1.5 { return "바로 앞이에요. 고개를 들어 보세요!" }
        // Without an arrow there is no direction to follow, so the advice
        // changes to what the distance alone can tell you.
        guard arrowAngle != nil else {
            return distance < 5
                ? "아주 가까워요. 주변을 둘러보세요."
                : "숫자가 줄어드는 쪽으로 걸어 보세요."
        }
        if distance < 5 { return "아주 가까워요. 화살표 방향으로 몇 걸음만." }
        return "화살표를 따라 천천히 걸어가세요."
    }

    private var background: some View {
        // Opaque first: this screen covers the compass, it does not tint it.
        ZStack {
            Color.black
            RadialGradient(colors: [member.color.opacity(0.28 * closeness + 0.06), .clear],
                           center: .center,
                           startRadius: 10,
                           endRadius: 480)
        }
        .ignoresSafeArea()
    }

    /// A tap every metre closer, getting sharper as you arrive.
    private func pulseIfCloser() {
        guard let distance = member.bestDistance else { return }
        let step = Int(distance.rounded(.down))
        guard step < lastHapticStep else {
            lastHapticStep = step
            return
        }
        lastHapticStep = step
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: distance < 2 ? .heavy : .light).impactOccurred()
        #endif
    }
}
