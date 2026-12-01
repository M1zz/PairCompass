import Combine
import CoreLocation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct CompassScreen: View {

    var onGoToGroup: () -> Void

    @Environment(AppModel.self) private var model

    // Accumulated (unwrapped) angles so rotation always takes the short way round.
    @State private var dialRotation: Double = 0
    @State private var needleRotations: [Int: Double] = [:]
    @State private var wasAligned = false
    @State private var now = Date()
    /// Last translation seen by the heading drag, so we can apply it incrementally.
    @State private var dragReference: CGFloat = 0
    /// The member whose close-range screen the user dismissed by hand.
    @State private var closeRangeDismissed: Int?

    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// Demo mode invents both the position and the heading, so it never needs
    /// CoreLocation permission to show something.
    private var isBlockedByPermission: Bool {
        !model.location.isAuthorized && !model.isDemoMode
    }

    private var closeRangeMember: AppModel.Member? {
        guard model.isCloseRange, let member = model.focusedMember else { return nil }
        return closeRangeDismissed == member.slot ? nil : member
    }

    var body: some View {
        NavigationStack {
            ZStack {
                background

                VStack(spacing: 14) {
                    // Above the grey-out, never inside it: the one control that
                    // has to stay live and legible when everything else dims.
                    if model.isInGroup {
                        sharingBar
                    }

                    Group {
                        if isBlockedByPermission {
                            permissionState
                        } else if !model.isInGroup {
                            noGroupState
                        } else if !model.isSharing {
                            pausedState
                        } else if model.others.isEmpty {
                            waitingState
                        } else {
                            compass
                        }
                    }
                    // Everything behind the switch goes quiet when sharing is off.
                    .grayscale(model.isSharing ? 0 : 1)
                    .opacity(model.isSharing ? 1 : 0.45)
                    .animation(.easeInOut(duration: 0.3), value: model.isSharing)
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
            }
            .navigationTitle("나침반")
            .navigationBarTitleDisplayMode(.inline)
            // The switch is not in a toolbar at all. `.bottomBar` shares its
            // strip with the floating tab bar, which clipped the label to a
            // sliver of green; the navigation bar clamps an item to a round
            // glass capsule and truncated it to 「공」. It lives in the content.
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.refreshNow() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .overlay {
            if let member = closeRangeMember {
                CloseRangeView(member: member) { closeRangeDismissed = member.slot }
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: closeRangeMember?.slot)
        .onReceive(clock) { value in
            now = value
            syncAngles()
        }
        .onChange(of: model.location.heading) { _, _ in syncAngles() }
        .onChange(of: model.simulatedHeading) { _, _ in syncAngles() }
        .onChange(of: model.others) { _, _ in syncAngles() }
        .onChange(of: model.isCloseRange) { _, isClose in
            // Once everyone is far apart again, the finder may pop up next time.
            if !isClose { closeRangeDismissed = nil }
        }
    }

    // MARK: - 콕 찌르기

    /// Sits under the readout rather than in the bottom toolbar: the bottom bar
    /// shares its strip with the floating tab bar, which swallowed the label.
    /// Here it also reads as what it is — an action aimed at the person the
    /// readout is currently about — and it is tinted in that person's colour.
    private func pokeButton(for member: AppModel.Member) -> some View {
        // `now` is read so the countdown re-renders every second.
        let _ = now
        let remaining = model.pokeCooldownRemaining(slot: member.slot)

        return Button {
            #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            #endif
            Task { await model.sendPoke(to: member.slot) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "hand.tap.fill")
                if remaining > 0 {
                    // A sent poke leaves the button counting down rather than
                    // just going grey, so the silence reads as "it went".
                    Text("보냈어요 · \(Int(remaining.rounded()))초")
                        .monospacedDigit()
                        .contentTransition(.numericText())
                } else {
                    Text("\(member.name) 콕 찌르기")
                }
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(member.color.opacity(remaining > 0 ? 0.10 : 0.18)))
            .foregroundStyle(remaining > 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(member.color))
        }
        .buttonStyle(.plain)
        .disabled(remaining > 0)
        .animation(.easeInOut(duration: 0.2), value: remaining > 0)
        .accessibilityHint("상대 폰에 알림을 보내 나침반을 켜 달라고 합니다")
    }

    // MARK: - The master switch

    /// The master switch — the first thing on the first screen, as a full-width
    /// row rather than a toolbar item. Both toolbars mangle it: the bottom one
    /// is shared with the floating tab bar, and the navigation bar clamps an
    /// item to a round capsule and truncates the words. Here it has room to say
    /// what it is, and it sits outside the grey-out so it stays readable and
    /// coloured when the rest of the screen goes quiet.
    private var sharingBar: some View {
        let isOn = model.isSharing
        let accent: Color = isOn ? .green : .secondary

        return Button {
            #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: isOn ? .rigid : .medium).impactOccurred()
            #endif
            model.isSharing.toggle()
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(isOn ? Color.green.opacity(0.22) : Color.gray.opacity(0.12))
                    Circle()
                        .strokeBorder(isOn ? Color.green.opacity(0.85) : Color.gray.opacity(0.35),
                                      lineWidth: 1.5)
                    Image(systemName: "power")
                        .font(.system(size: 15, weight: .bold))
                        .symbolEffect(.pulse, isActive: isOn)
                }
                .frame(width: 32, height: 32)
                .foregroundStyle(isOn ? Color.green : Color.gray)

                VStack(alignment: .leading, spacing: 1) {
                    Text(isOn ? "공유 중" : "공유 중지됨")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                    Text(subtitle(isOn: isOn))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Text(isOn ? "끄기" : "켜기")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(accent.opacity(0.16)))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isOn ? Color.green.opacity(0.10) : Color.gray.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isOn ? Color.green.opacity(0.35) : Color.gray.opacity(0.25),
                                  lineWidth: 1)
            )
        }
        .buttonStyle(PowerButtonStyle())
        .accessibilityLabel("내 위치 공유")
        .accessibilityValue(isOn ? "켬" : "끔")
        .accessibilityHint(subtitle(isOn: isOn))
        .animation(.easeInOut(duration: 0.3), value: isOn)
    }

    private func subtitle(isOn: Bool) -> String {
        guard isOn else { return "아무도 내 위치를 볼 수 없어요" }
        let count = model.others.count
        let every = "\(Int(model.pollInterval))초마다"
        return count == 0
            ? "\(every) 갱신 중 · 아직 멤버가 없어요"
            : "\(count)명과 \(every) 주고받는 중"
    }

    // MARK: - States

    private var pausedState: some View {
        ContentUnavailableView {
            Label("공유가 꺼져 있습니다", systemImage: "pause.circle")
        } description: {
            Text("맨 위 공유 버튼을 다시 켜면\n서로의 화살표가 바로 되살아납니다.")
        }
    }

    private var compass: some View {
        VStack(spacing: 16) {
            if model.isDemoMode {
                demoBanner
            }

            memberChips

            CompassDial(dialRotation: dialRotation,
                        needles: needles,
                        isAligned: model.isAligned)
                .animation(.easeOut(duration: 0.35), value: dialRotation)
                .animation(.easeOut(duration: 0.35), value: needleRotations)
                .contentShape(Circle())
                .gesture(headingDrag)

            if model.usesSimulatedHeading {
                Label("다이얼을 좌우로 드래그하면 몸을 돌리는 것처럼 방향이 바뀝니다",
                      systemImage: "hand.draw")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            readout

            Spacer(minLength: 0)

            statusFooter
        }
        .padding(.vertical, 12)
    }

    private var needles: [CompassDial.Needle] {
        model.members.compactMap { member in
            guard member.needleAngle != nil else { return nil }
            return CompassDial.Needle(
                id: member.slot,
                rotation: needleRotations[member.slot] ?? member.needleAngle ?? 0,
                color: member.color,
                isFocused: member.slot == model.focusedMember?.slot,
                isStale: member.snapshot.isStale,
                isPrecise: member.isPrecise
            )
        }
    }

    private func shortDistance(_ meters: CLLocationDistance) -> String {
        "\(Geo.formattedDistance(meters))\(Geo.distanceUnit(meters))"
    }

    /// One tappable chip per member, in that member's colour.
    private var memberChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.members) { member in
                    let isFocused = member.slot == model.focusedMember?.slot
                    Button {
                        model.focusedSlot = isFocused ? nil : member.slot
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(member.color)
                                .frame(width: 9, height: 9)
                            Text(member.name)
                                .fontWeight(.semibold)
                            if let distance = member.bestDistance {
                                Text(shortDistance(distance))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            if let height = member.height, !height.isSameLevel {
                                Image(systemName: height.symbolName)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(member.color)
                            }
                            if member.isPrecise {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                    .font(.caption2)
                                    .foregroundStyle(member.color)
                            }
                        }
                        .font(.footnote)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Capsule().fill(member.color.opacity(isFocused ? 0.22 : 0.08))
                        )
                        .overlay(
                            Capsule().strokeBorder(member.color.opacity(isFocused ? 0.8 : 0.25),
                                                   lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var demoBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: model.demoScenario.symbolName)
            VStack(alignment: .leading, spacing: 1) {
                Text("데모 모드 · \(model.demoMemberCount)명 그룹")
                    .font(.footnote.weight(.semibold))
                Text(model.demoScenario.title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("끝내기") { model.stopDemo() }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    /// Only active when nothing real is supplying a heading, so a physical
    /// compass is never fighting a finger.
    private var headingDrag: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard model.usesSimulatedHeading else { return }
                let delta = value.translation.width - dragReference
                dragReference = value.translation.width
                // Dragging right spins the bezel clockwise, i.e. turning left.
                model.rotateSimulatedHeading(by: -Double(delta) * 0.6)
            }
            .onEnded { _ in dragReference = 0 }
    }

    private var readout: some View {
        VStack(spacing: 6) {
            if let member = model.focusedMember {
                if let distance = member.bestDistance {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Geo.formattedDistance(distance))
                            .font(.system(size: 56, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(Geo.distanceUnit(distance))
                            .font(.system(size: 24, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("위치를 기다리는 중")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Text(member.name)
                        .fontWeight(.semibold)
                        .foregroundStyle(member.color)
                    if let bearing = member.bearing {
                        Text("· \(Geo.compassPoint(for: bearing))쪽 \(Int(bearing.rounded()))°")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)

                if let height = member.height, !height.isSameLevel {
                    floorBadge(for: member, height: height)
                }

                trendLabel(for: member)

                pokeButton(for: member)
                    .padding(.top, 4)

                // A poke that could not be sent has to say so here, next to the
                // button that was pressed — not only in the 그룹 탭.
                if let error = model.pokeError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .transition(.opacity)
                }
            }
        }
    }

    /// The department-store case: right on top of you on the map, one floor up.
    private func floorBadge(for member: AppModel.Member, height: HeightRelation) -> some View {
        HStack(spacing: 6) {
            Image(systemName: height.symbolName)
            Text(height.label)
                .fontWeight(.semibold)
            Text(height.detail)
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .foregroundStyle(member.color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(member.color.opacity(0.14)))
    }

    @ViewBuilder
    private func trendLabel(for member: AppModel.Member) -> some View {
        if member.isPrecise {
            Label("정밀 신호로 추적 중", systemImage: "dot.radiowaves.left.and.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(member.color)
        } else if member.isWithinGPSNoise {
            Label("GPS 오차 범위예요. 가까이 가면 정밀 모드로 바뀝니다",
                  systemImage: "scope")
                .font(.caption)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
        } else {
            switch member.trend {
            case .closer:
                Label("가까워지는 중", systemImage: "arrow.down.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            case .farther:
                Label("멀어지는 중", systemImage: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            case .steady:
                Label("거리 유지", systemImage: "equal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .unknown:
                EmptyView()
            }
        }
    }

    private var statusFooter: some View {
        VStack(spacing: 10) {
            if let member = model.focusedMember {
                Label(
                    "\(Geo.freshnessLabel(for: member.snapshot.updatedAt, now: now)) 업데이트",
                    systemImage: member.snapshot.isStale
                        ? "exclamationmark.triangle"
                        : "dot.radiowaves.left.and.right"
                )
                .font(.footnote)
                .foregroundStyle(member.snapshot.isStale ? .orange : .secondary)
            }

            // In demo mode the drag hint above already explains the situation.
            if !model.location.isHeadingHardwareAvailable && !model.usesSimulatedHeading {
                Label("이 기기에서는 방위 센서를 쓸 수 없어 화면 위쪽을 북쪽으로 가정합니다",
                      systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }

            if case .failed(let message) = model.syncStatus {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var waitingState: some View {
        ContentUnavailableView {
            Label("아직 아무도 들어오지 않았어요", systemImage: "person.2.wave.2")
        } description: {
            Text("그룹 코드 \(model.formattedGroupCode) 를 알려주세요.\n상대가 들어오면 색깔 화살표가 생깁니다.")
        } actions: {
            Button("코드 공유하기", action: onGoToGroup)
                .buttonStyle(.borderedProminent)
        }
    }

    private var noGroupState: some View {
        ContentUnavailableView {
            Label("그룹이 없습니다", systemImage: "person.3.sequence")
        } description: {
            Text("2~4명이 같은 코드를 쓰면\n서로를 각자의 색 화살표로 가리킵니다.")
        } actions: {
            Button("그룹 만들기 / 참여하기", action: onGoToGroup)
                .buttonStyle(.borderedProminent)

            Button {
                model.startDemo()
            } label: {
                Label("가상 그룹으로 먼저 체험하기", systemImage: "wand.and.stars")
            }
        }
    }

    private var permissionState: some View {
        ContentUnavailableView {
            Label("위치 권한이 필요합니다", systemImage: "location.slash")
        } description: {
            Text("방향과 거리를 계산하려면 위치 접근을 허용해 주세요.\n권한 없이 동작만 보고 싶다면 데모로 체험할 수 있습니다.")
        } actions: {
            Button("설정 열기") {
                #if canImport(UIKit)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                #endif
            }
            .buttonStyle(.borderedProminent)

            Button {
                model.startDemo()
            } label: {
                Label("데모로 체험하기", systemImage: "wand.and.stars")
            }
        }
    }

    private var background: some View {
        LinearGradient(colors: [Color(white: 0.07), Color.black],
                       startPoint: .top,
                       endPoint: .bottom)
            .ignoresSafeArea()
    }

    // MARK: - Angle smoothing

    private func syncAngles() {
        let heading = model.effectiveHeading ?? 0
        dialRotation += Geo.shortestDelta(from: dialRotation, to: -heading)

        var updated: [Int: Double] = [:]
        for member in model.members {
            guard let target = member.needleAngle else { continue }
            let current = needleRotations[member.slot] ?? target
            updated[member.slot] = current + Geo.shortestDelta(from: current, to: target)
        }
        needleRotations = updated

        triggerAlignmentHapticIfNeeded()
    }

    private func triggerAlignmentHapticIfNeeded() {
        let focused = model.focusedMember
        let aligned = model.isAligned && !(focused?.snapshot.isStale ?? true)
        if aligned && !wasAligned {
            #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            #endif
        }
        wasAligned = aligned
    }
}

/// Presses in like a hardware button rather than dimming like a link.
private struct PowerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6),
                       value: configuration.isPressed)
    }
}

#Preview {
    CompassScreen(onGoToGroup: {})
        .environment(AppModel())
        .preferredColorScheme(.dark)
}
