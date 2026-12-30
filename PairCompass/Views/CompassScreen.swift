import LeeoKit
import Combine
import CoreLocation
import SwiftUI
import UIKit

struct CompassScreen: View {

    var onGoToGroup: () -> Void

    @Environment(AppModel.self) private var model

    // Accumulated (unwrapped) angles so rotation always takes the short way round.
    @State private var dialRotation: Double = 0
    @State private var needleRotations: [Int: Double] = [:]
    @State private var now = Date()
    @State private var dragReference: CGFloat = 0
    /// Heartbeats since the two of us turned to each other.
    /// Bumped by every signal sent or received; the dial and the screen pulse once.
    @State private var beat = 0
    @State private var stage = SignalStage()
    @State private var lastSignalTap = Date.distantPast
    /// My back is turned on the person the compass is about.
    @State private var isSulking = false
    /// How the mutual moment colours the screen. Empty until chosen once.
    @AppStorage(MutualStyle.storageKey) private var mutualStyleRaw = ""
    @State private var showsStyleChooser = false
    @EnvironmentObject private var pro: LeeoStore
    @State private var paywall: ProFeature?
    @State private var showsLooks = false
    /// `-OpenInvite YES` opens the invitation at launch, for a screenshot.
    @State private var showsInvite = UserDefaults.standard.bool(forKey: "OpenInvite")
    /// `-OpenFacedDays YES` opens the calendar at launch, for a screenshot.
    @State private var showsFacedDays = UserDefaults.standard.bool(forKey: "OpenFacedDays")
    /// Where the middle of the dial sits on screen: the colour starts there.
    @State private var dialCenterY: CGFloat?

    private var mutualStyle: MutualStyle { MutualStyle(rawValue: mutualStyleRaw) ?? .none }
    /// The screen is filled with seat colours right now, so what sits on it turns white.
    private var isColored: Bool { model.isMutual && mutualStyle != .none }

    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var isBlockedByPermission: Bool {
        !model.location.isAuthorized && !model.isDemoMode
            && model.location.authorizationStatus != .notDetermined
    }

    var body: some View {
        NavigationStack {
            ZStack {
                background

                VStack(spacing: 12) {
                    if model.isInGroup {
                        topBar
                        notificationHint
                        lookerElsewhereBanner
                        meetupBanner
                    }

                    Group {
                        if !model.isInGroup {
                            WelcomeView(onJoin: onGoToGroup)
                        } else if isBlockedByPermission {
                            permissionState
                        } else if !model.isSharing {
                            pausedState
                        } else if model.others.isEmpty, !model.absentMembers.isEmpty {
                            awayState
                        } else if model.others.isEmpty {
                            waitingState
                        } else {
                            compass
                        }
                    }
                    .grayscale(model.isSharing || !model.isInGroup ? 0 : 1)
                    .opacity(model.isSharing || !model.isInGroup ? 1 : 0.45)
                    .animation(.easeInOut(duration: 0.3), value: model.isSharing)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 8)
                .frame(maxWidth: 560)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onReceive(clock) { value in
            now = value
            syncAngles()
        }
        .onChange(of: model.location.heading) { _, _ in syncAngles() }
        .onChange(of: model.simulatedHeading) { _, _ in syncAngles() }
        .onChange(of: model.others) { _, _ in syncAngles() }
        .onChange(of: model.facingMemberID) { _, newValue in
            if newValue != nil { UISelectionFeedbackGenerator().selectionChanged() }
        }
        .onChange(of: model.isMutual) { _, isMutual in
            if isMutual { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            // The moment should not end because the screen went to sleep.
            UIApplication.shared.isIdleTimerDisabled = isMutual
            // Asked once, after the first moment is over rather than on top of it.
            if !isMutual, mutualStyleRaw.isEmpty, !model.isScripted { showsStyleChooser = true }
        }
        .sheet(isPresented: $showsStyleChooser, onDismiss: {
            // Swiped away without choosing: leave the screen as it was.
            if mutualStyleRaw.isEmpty { mutualStyleRaw = MutualStyle.none.rawValue }
        }) {
            MutualStyleChooser(theirColor: model.focusedMember?.color ?? .orange,
                               myColor: model.myColor) { mutualStyleRaw = $0.rawValue }
        }
        .sheet(isPresented: $showsFacedDays) {
            NavigationStack { FacedDaysScreen() }
        }
        .sheet(isPresented: $showsInvite) { InviteShareSheet() }
        .sheet(isPresented: $showsLooks) {
            NavigationStack { LooksScreen() }
        }
        .proPaywall($paywall, store: pro)
        .onChange(of: model.widgetLink) { _, link in
            guard let link else { return }
            model.widgetLink = nil
            switch link {
            case .looks: if pro.hasPro { showsLooks = true } else { paywall = .widget }
            case .pro: paywall = .widget
            }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: model.incomingSignal) { _, signal in
            guard let signal, let member = model.members.first(where: { $0.slot == signal.slot }) else { return }
            // A burst comes in as a stream, one light after another.
            let gap = 0.14
            for index in 0..<signal.count {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * gap) {
                    launch(SignalFlight(color: signalColor(member), angle: member.needleAngle ?? 0, inbound: true))
                }
            }
            Self.feelApproach()
            Task {
                try? await Task.sleep(for: .seconds(SignalFlight.travel))
                Self.feelArrival()
                beat += 1
                for index in 1..<max(signal.count, 1) {
                    try? await Task.sleep(for: .seconds(gap))
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
                    if index == signal.count - 1 { beat += 1 }
                }
            }
        }
        .sensoryFeedback(trigger: isSulking) { _, sulking in
            sulking ? .impact(weight: .heavy) : nil
        }
        .sensoryFeedback(trigger: approachStep) { old, new in
            // Only on the way in: each click is a little harder than the last.
            guard new > 0, old == 0 || new < old else { return nil }
            return .impact(weight: .light, intensity: 1.0 - Double(new) / 12)
        }
    }

    /// Their signal on its way in: faint ticks that grow as it comes closer.
    private static func feelApproach() {
        let light = UIImpactFeedbackGenerator(style: .light)
        for (at, strength) in [(0.25, 0.25), (0.5, 0.4), (0.7, 0.55), (0.85, 0.7), (0.97, 0.85)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + at * SignalFlight.travel) {
                light.impactOccurred(intensity: strength)
            }
        }
    }

    /// Mine leaving: one firm push, then ticks fading into the distance.
    private static func feelLaunch() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        let light = UIImpactFeedbackGenerator(style: .light)
        for (at, strength) in [(0.12, 0.8), (0.3, 0.55), (0.5, 0.35), (0.72, 0.2)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + at * SignalFlight.travel) {
                light.impactOccurred(intensity: strength)
            }
        }
    }

    /// Two signals meeting halfway: a soft, bubbly 뽁.
    private static func feelPop() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
        }
    }

    /// Their signal landing: three knocks, hard to soft.
    private static func feelArrival() {
        let heavy = UIImpactFeedbackGenerator(style: .heavy)
        heavy.impactOccurred(intensity: 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { heavy.impactOccurred(intensity: 0.8) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.5)
        }
    }

    private func launch(_ flight: SignalFlight) {
        guard let wait = stage.launch(flight) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { Self.feelPop() }
    }

    /// On a screen full of their colour, their light would vanish.
    private func signalColor(_ member: AppModel.Member) -> Color {
        isColored ? .white : member.color
    }

    private func sendSignal(to member: AppModel.Member) {
        // Tap as fast as you like; only a finger bounce is ignored.
        guard Date().timeIntervalSince(lastSignalTap) > 0.06 else { return }
        lastSignalTap = Date()
        Self.feelLaunch()
        beat += 1
        launch(SignalFlight(color: signalColor(member), angle: member.needleAngle ?? 0, inbound: false))
        Task { await model.sendSignal(to: member) }
    }

    /// While facing each other, the readout is one thing: send them a signal.
    private func signalButton(_ member: AppModel.Member) -> some View {
        let tint = signalColor(member)
        return Button { sendSignal(to: member) } label: {
            VStack(spacing: 8) {
                ZStack {
                    Circle().fill(tint.opacity(0.22))
                    Circle().stroke(tint.opacity(0.6), lineWidth: 2)
                    Image(systemName: "hand.tap.fill").font(.system(size: 30))
                }
                .frame(width: 78, height: 78)
                Text("눌러서 신호 보내기")
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(member.name)님에게 신호 보내기")
        .accessibilityHint("상대 폰이 진동하고 화면에 빛이 날아가요")
    }

    /// They are already looking my way and I am turning in: the last 60° are
    /// cut into steps so the turn clicks under the hand, like a dial finding
    /// its notch. Zero when there is nothing to build up to.
    private var approachStep: Int {
        guard !model.isMutual, let member = model.focusedMember, member.isFacingMe,
              !member.snapshot.isStale,
              let angle = member.needleAngle
        else { return 0 }
        let off = Geo.offAxis(angle)
        return off < 60 ? Int(off / 6) + 1 : 0
    }

    /// It is the promised time and they are already there, looking my way:
    /// how near I am to them as I turn. Nil when nobody is waiting.
    private var waitingApproach: Double? {
        let _ = now
        guard !model.isMutual, let member = model.focusedMember, member.isFacingMe,
              !member.snapshot.isStale, let angle = member.needleAngle,
              let meetup = model.meetups.current(with: member.memberID, in: model.groupCode),
              meetup.isTime(), !model.meetups.isKept(meetup)
        else { return nil }
        return Meetup.approach(offAxis: Geo.offAxis(angle))
    }

    // MARK: - The compass

    private var compass: some View {
        VStack(spacing: 14) {
            if model.members.count > 1 {
                memberChips
            }

            headline

            CompassDial(dialRotation: dialRotation,
                        needles: needles,
                        isAligned: model.facingMemberID != nil,
                        isMutual: model.isMutual,
                        mutualColor: isColored ? .white : model.focusedMember?.color ?? .orange,
                        beat: beat,
                        waitingApproach: waitingApproach,
                        isSulking: isSulking)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midY } action: { dialCenterY = $0 }
                // The dial is the screen: it takes the room first, the words fit around it.
                .layoutPriority(1)
                .padding(.top, 6)
                .contentShape(Circle())
                .gesture(simulatedHeadingDrag)
                .animation(.easeInOut(duration: 0.4), value: model.isMutual)
                .accessibilityElement()
                .accessibilityLabel(accessibilityDial)
                .overlay { SignalFlightsLayer(stage: stage) }

            readout
        }
    }

    private var needles: [CompassDial.Needle] {
        // One to one: only the person I picked gets an arrow.
        guard let member = model.focusedMember, let angle = member.needleAngle else { return [] }
        return [CompassDial.Needle(id: member.slot,
                                   rotation: needleRotations[member.slot] ?? angle,
                                   // On a screen full of their colour the arrow would vanish.
                                   color: isColored ? .white : member.color,
                                   isFocused: true,
                                   isStale: member.snapshot.isStale)]
    }

    /// The one sentence that says where we are in the moment.
    @ViewBuilder
    private var headline: some View {
        if let member = model.focusedMember {
            VStack(spacing: 6) {
                if model.isMutual {
                    Text("지금 서로 마주보고 있어요")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(isColored ? .white : member.color)
                    Text("\(member.name)님도 당신 쪽을 보고 있어요")
                        .font(.subheadline)
                        .foregroundStyle(isColored ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                } else if isSulking {
                    Text("흥, 등 돌리고 있어요")
                        .font(.title3.weight(.bold))
                    Text(member.isFacingMe
                         ? String(localized: "\(member.name)님이 보고 있는데요")
                         : String(localized: "삐진 게 아니라면 돌아서 주세요"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if waitingApproach != nil {
                    Text("\(member.name)님이 기다리고 있어요")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(member.color)
                    Text("화살표 쪽으로 돌아서 만나러 가요")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if member.isFacingMe {
                    Text("\(member.name)님이 당신 쪽을 보고 있어요")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(member.color)
                    Text("화살표 쪽으로 돌아서 마주봐 주세요")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if model.facingMemberID != nil {
                    Text("\(member.name)님 쪽을 보고 있어요")
                        .font(.title3.weight(.bold))
                    Text("\(member.name)님도 돌아보면 알려 드릴게요")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if model.effectiveHeading == nil {
                    Text("방향을 찾고 있어요")
                        .font(.title3.weight(.bold))
                    Text("폰을 8자로 천천히 움직여 보세요")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("화살표 쪽에 \(member.name)님이 있어요")
                        .font(.title3.weight(.bold))
                    Text(model.usesSimulatedHeading
                         ? String(localized: "나침반을 좌우로 끌어서 돌려 보세요")
                         : String(localized: "폰을 들고 화살표 쪽으로 돌아서 보세요"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .animation(.easeInOut(duration: 0.25), value: model.isMutual)
        }
    }

    @ViewBuilder
    private var readout: some View {
        if let member = model.focusedMember {
            VStack(spacing: 10) {
                if let distance = member.distance {
                    Text(Geo.formattedDistance(distance))
                        .font(.system(.title, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                    if distance > PartnerClock.minimumDistance {
                        PartnerClockLine(coordinate: member.snapshot.coordinate,
                                         onLocked: pro.hasPro ? nil : { paywall = .partnerClock })
                            .foregroundStyle(isColored ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    }
                }

                if model.isMutual, let since = model.mutualSince {
                    Text("\(Int(now.timeIntervalSince(since)))초째 마주보는 중")
                        .font(.footnote.weight(.medium))
                        .leeoRolling(Int(now.timeIntervalSince(since)))
                        .foregroundStyle(isColored ? .white : member.color)
                    signalButton(member)
                } else {
                    presence(member)
                    // One small line at most: what matters most about this arrow.
                    if !member.isFacingMe, let lastFaced = member.snapshot.lastFaced(model.memberID) {
                        // Free as before; tapping opens every look (Pro).
                        Button {
                            if pro.hasPro { showsLooks = true } else { paywall = .lookHistory }
                        } label: {
                            Text("\(member.name)님이 \(lastFaced, format: .relative(presentation: .named)) 당신 쪽을 봤어요")
                                .font(.footnote)
                                .foregroundStyle(member.color)
                                .multilineTextAlignment(.center)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("나를 바라본 기록을 열어요")
                    } else if member.isRoughDirection {
                        Label("가까워서 대충 그쪽을 봐도 마주본 걸로 쳐요", systemImage: "scope")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    // Always there unless they are already looking: someone
                    // who left the app is exactly who needs calling back.
                    if model.facingMemberID == member.memberID {
                        lookingActions(member)
                    } else if member.snapshot.isStale || !member.isFacingMe {
                        pokeButton(slot: member.slot, name: member.name, color: member.color)
                    }
                    meetupButton(member)
                }

                if case .failed(let message) = model.syncStatus {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    /// Is the other phone with us right now? A beacon younger than three
    /// minutes means the app is open there; older, and the arrow is a memory.
    private func presence(_ member: AppModel.Member) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(member.snapshot.isStale ? Color.clear : Color.green)
                .strokeBorder(member.snapshot.isStale ? Color.gray : Color.green, lineWidth: 1.5)
                .frame(width: 8, height: 8)
            if member.snapshot.isStale {
                Text("\(member.snapshot.updatedAt, format: .relative(presentation: .named)) 위치예요")
            } else {
                Text("지금 접속 중")
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    /// Which group the compass is about. Only there with more than one.
    private var groupSwitcher: some View {
        Menu {
            ForEach(model.memberships) { membership in
                Button {
                    Task { await model.switchGroup(to: membership.code) }
                } label: {
                    if membership.code == model.groupCode {
                        Label(membership.title, systemImage: "checkmark")
                    } else {
                        Text(membership.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "person.2.fill").font(.caption)
                Text(model.groupTitle)
                    .lineLimit(2).minimumScaleFactor(0.7)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(.white.opacity(0.08)))
        }
        .accessibilityLabel("그룹 바꾸기")
    }

    /// Who the compass is about. One at a time: the picked one is drawn big in
    /// their colour, the rest small. Someone else looking my way blinks an eye.
    private var memberChips: some View {
        HStack(spacing: 8) {
            ForEach(model.members) { member in
                let isFocused = member.slot == model.focusedMember?.slot
                Button {
                    guard !isFocused else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    model.focusedSlot = member.slot
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(member.snapshot.isStale ? Color.clear : (isFocused ? Color.white : member.color))
                            .strokeBorder(isFocused ? Color.white : member.color, lineWidth: 1.5)
                            .frame(width: 8, height: 8)
                        Text(member.name).lineLimit(2).minimumScaleFactor(0.7)
                        if member.isFacingMe, !isFocused {
                            Image(systemName: "eye.fill")
                                .font(.caption2)
                                .phaseAnimator([1.0, 0.25]) { eye, opacity in eye.opacity(opacity) }
                                    animation: { _ in .easeInOut(duration: 0.5) }
                        }
                    }
                    .font(isFocused ? .subheadline.weight(.bold) : .footnote)
                    .foregroundStyle(isFocused ? AnyShapeStyle(.white) : AnyShapeStyle(member.color))
                    .padding(.horizontal, isFocused ? 14 : 10)
                    .padding(.vertical, isFocused ? 8 : 6)
                    .background(Capsule().fill(isFocused ? member.color : member.color.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isFocused ? .isSelected : [])
            }
        }
        .animation(.snappy(duration: 0.25), value: model.focusedMember?.slot)
    }

    // MARK: - 마주보자

    private func pokeButton(slot: Int, name: String, color: Color) -> some View {
        let _ = now
        let remaining = model.pokeCooldownRemaining(slot: slot)

        return VStack(spacing: 6) {
            pokeCapsule(slot: slot, name: name, color: color, remaining: remaining)
                .leeoShake(trigger: model.pokeError, when: model.pokeError != nil)
            // A failed send used to be reported only in 그룹 탭, so the button
            // looked as if it had worked.
            if remaining == 0, let error = model.pokeError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// Turned towards them: 바라보기 has already happened (they will see "you
    /// looked my way"), and 알리기 tells them now, with a notification.
    private func lookingActions(_ member: AppModel.Member) -> some View {
        let _ = now
        let remaining = model.glanceCooldownRemaining(slot: member.slot)
        return VStack(spacing: 8) {
            Label("\(member.name)님에게 바라본 기록이 남았어요", systemImage: "eye.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(isColored ? AnyShapeStyle(.white) : AnyShapeStyle(member.color))

            Button {
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                if pro.hasPro {
                    Task { await model.sendGlance(to: member.slot) }
                } else {
                    paywall = .glance
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: remaining > 0 ? "checkmark" : "paperplane.fill")
                    if remaining > 0 {
                        Text("알렸어요 · \(Int(remaining.rounded()))초")
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    } else {
                        Text("보고 있다고 알리기")
                        if !pro.hasPro { ProBadge() }
                    }
                }
                .font(.subheadline.weight(.medium))
                .lineLimit(2).minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Capsule().fill(member.color.opacity(remaining > 0 ? 0.10 : 0.18)))
                .foregroundStyle(remaining > 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(member.color))
            }
            .buttonStyle(.plain)
            .disabled(remaining > 0)
            .accessibilityHint("상대 폰에 지금 바라보고 있다는 알림을 보내요")
            .leeoShake(trigger: model.pokeError, when: model.pokeError != nil)

            if remaining == 0, let error = model.pokeError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func pokeCapsule(slot: Int, name: String, color: Color,
                             remaining: TimeInterval) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            Task { await model.sendPoke(to: slot) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: remaining > 0 ? "checkmark" : "bell.fill")
                if remaining > 0 {
                    Text("보냈어요 · \(Int(remaining.rounded()))초")
                        .monospacedDigit()
                        .contentTransition(.numericText())
                } else {
                    Text("\(name)님에게 마주보자고 하기")
                }
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(2).minimumScaleFactor(0.7)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Capsule().fill(color.opacity(remaining > 0 ? 0.10 : 0.18)))
            .foregroundStyle(remaining > 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(color))
        }
        .buttonStyle(.plain)
        .disabled(remaining > 0)
        .accessibilityHint("상대 폰에 알림을 보내 앱을 열어 달라고 합니다")
    }

    /// Somebody not on the compass is turned my way: in this group, or in
    /// another one. The compass never switches by itself; this offers to.
    @ViewBuilder
    private var lookerElsewhereBanner: some View {
        if let looker = model.lookerHere {
            lookerBanner(text: String(localized: "\(looker.name)님이 당신 쪽을 보고 있어요"),
                         color: looker.color, id: "here-\(looker.slot)") {
                UISelectionFeedbackGenerator().selectionChanged()
                model.focusedSlot = looker.slot
            }
        } else if let looker = model.lookerElsewhere, !model.isDemoGroup {
            lookerBanner(text: String(localized: "\(looker.membership.title) 그룹의 \(looker.name)님이 당신 쪽을 보고 있어요"),
                         color: .orange, id: looker.membership.code) {
                Task { await model.switchGroup(to: looker.membership.code) }
            }
        }
    }

    private func lookerBanner(text: String, color: Color, id: String,
                              action: @escaping () -> Void) -> some View {
        banner(icon: "eye.fill", text: text, color: color, id: id, action: action)
    }

    private func banner(icon: String, text: String, color: Color, id: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                Text(text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text("보기").fontWeight(.semibold)
            }
            .font(.footnote)
            .padding(12)
            .background(color.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(color)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: id)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: - 만나기 약속

    /// Somebody waits for my answer, or it is time to meet.
    @ViewBuilder
    private var meetupBanner: some View {
        let _ = now
        if let meetup = model.meetups.happening(), !model.isMutual {
            let pair = model.meetups.pair(for: meetup)
            banner(icon: "calendar.badge.clock", text: String(localized: "\(pair.name)님과 만날 시간이에요"),
                   color: pair.color, id: "time-\(meetup.id)") { model.goMeet(pair) }
        } else if let meetup = model.meetups.asked() {
            let pair = model.meetups.pair(for: meetup)
            banner(icon: "calendar.badge.plus", text: String(localized: "\(pair.name)님이 만나자고 해요. \(meetup.when)"),
                   color: pair.color, id: "asked-\(meetup.id)") { model.openedMeetup = pair }
        }
    }

    /// The promise with the person on the compass, or a way to make one.
    @ViewBuilder
    private func meetupButton(_ member: AppModel.Member) -> some View {
        let _ = now
        let meetup = model.meetups.current(with: member.memberID, in: model.groupCode)
        // An unanswered ask is already in the banner.
        if meetup?.awaitsAnswer(from: model.memberID) != true,
           let pair = model.meetupPairsHere.first(where: { $0.partner.memberID == member.memberID }) {
            Button { model.openedMeetup = pair } label: {
                HStack(spacing: 6) {
                    if let meetup {
                        MeetupStateLabel(meetup: meetup)
                        Text(verbatim: meetup.when)
                    } else {
                        Image(systemName: "calendar.badge.clock")
                        Text("만나기 약속 잡기")
                        if !pro.hasPro { ProBadge() }
                    }
                }
                .font(.body)
                .lineLimit(2).minimumScaleFactor(0.7)
                .foregroundStyle(isColored ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// Shown until this phone can be invited. Without it the only way to find
    /// out was a button in 그룹 탭.
    @ViewBuilder
    private var notificationHint: some View {
        let status = model.push.authorizationStatus
        if !model.isDemoMode, model.push.hasLoadedAuthorization,
           status == .notDetermined || status == .denied {
            Button {
                if status == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                } else {
                    Task { await model.enablePokes() }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bell.slash.fill")
                    Text("알림을 켜야 상대가 부를 때 알 수 있어요")
                        .lineLimit(2).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Text("켜기").fontWeight(.semibold)
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Top bar

    /// Everything that is not the compass, in one slim row: which group,
    /// how many days we have faced, and the master switch.
    private var topBar: some View {
        HStack(spacing: 8) {
            if model.memberships.count > 1, !model.isDemoGroup {
                groupSwitcher
            } else {
                Text(model.groupTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
            if model.facedDayCount > 0 {
                Button { showsFacedDays = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "heart.fill")
                        Text(verbatim: "\(model.facedDayCount)").monospacedDigit()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isColored ? AnyShapeStyle(.white) : AnyShapeStyle(Color.pink))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(.white.opacity(isColored ? 0.2 : 0.08)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("함께 마주본 날 \(model.facedDayCount)일")
            }
            sharingSwitch
        }
        .foregroundStyle(isColored ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
    }

    private var sharingSwitch: some View {
        let isOn = model.isSharing
        return Button {
            UIImpactFeedbackGenerator(style: isOn ? .rigid : .medium).impactOccurred()
            model.setSharing(!isOn)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "power").font(.caption.weight(.bold))
                Text(isOn ? "방향 나누는 중" : "꺼짐")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isOn ? (isColored ? Color.white : Color.green) : Color.gray)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill((isOn ? Color.green : Color.gray).opacity(isColored ? 0.3 : 0.16)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? String(localized: "방향 나누기 켜짐") : String(localized: "방향 나누기 꺼짐"))
        .accessibilityHint("멀리선 약 500m, 가까우면 약 25m 단위로 보내요")
    }

    // MARK: - Other states

    private var waitingState: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "hourglass")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("상대를 기다리고 있어요")
                .font(.title3.weight(.bold))
            Text("이 코드를 보내 주세요. 상대가 입력하면 바로 화살표가 생겨요.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(model.formattedGroupCode)
                .font(.system(.largeTitle, design: .monospaced).weight(.bold))
                .textSelection(.enabled)
            Button { showsInvite = true } label: {
                Label("코드 보내기", systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(Color.orange.opacity(0.2)))
            }
            Spacer()
            Spacer()
        }
    }

    /// Someone I have met has switched sharing off. There is no arrow to
    /// show, but they can still be asked to come back.
    private var awayState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "bell.and.waves.left.and.right")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("상대가 지금은 꺼 두었어요")
                .font(.title3.weight(.bold))
            Text("마주보자고 부르면 상대 폰에 알림이 가요.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            ForEach(model.absentMembers) { known in
                pokeButton(slot: known.slot,
                           name: known.name.isEmpty ? String(localized: "친구") : known.name,
                           color: GroupSlot.color(for: known.slot))
            }
            Spacer()
            Spacer()
        }
    }

    private var pausedState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "moon.zzz.fill")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("지금은 꺼져 있어요")
                .font(.title3.weight(.bold))
            Text("켜면 서로의 방향이 다시 보여요.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Spacer()
        }
    }

    private var permissionState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "location.slash")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("위치 권한이 필요해요")
                .font(.title3.weight(.bold))
            Text("상대가 어느 쪽에 있는지 계산하려면 대략적인 위치가 필요해요.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("설정 열기") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
            Spacer()
            Spacer()
        }
    }

    private var background: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.09)
            if let color = model.focusedMember?.color {
                if mutualStyle == .none {
                    if model.isMutual {
                        RadialGradient(colors: [color.opacity(0.4), .clear],
                                       center: .center, startRadius: 20, endRadius: 420)
                            // The whole room breathes with the beat.
                            .keyframeAnimator(initialValue: 0.6, trigger: beat) { glow, opacity in
                                glow.opacity(opacity)
                            } keyframes: { _ in
                                KeyframeTrack {
                                    CubicKeyframe(1.0, duration: 0.1)
                                    CubicKeyframe(0.6, duration: 0.75)
                                }
                            }
                            .transition(.opacity)
                        // 마주 본 동안 하늘에 오로라가 일렁인다 (LeeoKit 효과).
                        Color.clear
                            .leeoAurora(level: .subtle)
                            .transition(.opacity)
                    }
                } else {
                    GeometryReader { proxy in
                        let centerY = dialCenterY.map { $0 - proxy.frame(in: .global).minY }
                            ?? proxy.size.height / 2
                        ZStack {
                            if model.isMutual {
                                seatColors(their: color, size: proxy.size, centerY: centerY)
                            }
                        }
                        .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: model.isMutual)
    }

    /// The screen taken over by seat colours, starting from the middle of the
    /// dial: theirs alone, or theirs from above meeting mine from below.
    @ViewBuilder
    private func seatColors(their: Color, size: CGSize, centerY: CGFloat) -> some View {
        let center = CGPoint(x: size.width / 2, y: centerY)

        if mutualStyle == .flood {
            let reach = 2 * hypot(size.width / 2, max(centerY, size.height - centerY))
            Circle()
                .fill(their)
                .overlay(Circle().fill(MutualStyle.shade))
                .frame(width: reach, height: reach)
                .position(center)
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.01, anchor: UnitPoint(x: 0.5, y: centerY / size.height)),
                    removal: .opacity))
        } else {
            Rectangle()
                .fill(their)
                .overlay(MutualStyle.shade)
                .frame(height: centerY)
                .frame(maxHeight: .infinity, alignment: .top)
                .transition(.move(edge: .top))
            Rectangle()
                .fill(model.myColor)
                .overlay(MutualStyle.shade)
                .frame(height: size.height - centerY)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .transition(.move(edge: .bottom))
            // Where the two colours touch.
            Rectangle()
                .fill(.white)
                .frame(height: 2)
                .blur(radius: 3)
                .position(center)
                .transition(.opacity)
        }

        // The colour breathes with the beat, from the dial outward.
        Circle()
            .fill(RadialGradient(colors: [.white.opacity(0.4), .clear],
                                 center: .center, startRadius: 0, endRadius: 280))
            .frame(width: 560, height: 560)
            .position(center)
            .keyframeAnimator(initialValue: 0.0, trigger: beat) { glow, opacity in
                glow.opacity(opacity)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(1.0, duration: 0.1)
                    CubicKeyframe(0.0, duration: 0.75)
                }
            }
            .transition(.opacity)
    }

    private var accessibilityDial: String {
        guard let member = model.focusedMember, let angle = member.needleAngle else {
            return String(localized: "나침반")
        }
        let degrees = Int(Geo.offAxis(angle).rounded())
        if model.isMutual { return String(localized: "\(member.name)님과 서로 마주보고 있어요") }
        let side = Geo.normalized(angle) < 180 ? String(localized: "오른쪽") : String(localized: "왼쪽")
        return String(localized: "\(member.name)님은 \(side)으로 \(degrees)도")
    }

    // MARK: - Angles

    /// Facing almost exactly the wrong way counts as sulking. A wider band
    /// to stop again, so a hand hovering at the edge does not stutter.
    private func updateSulking() {
        var off: Double?
        if model.isSharing, let member = model.focusedMember, !member.snapshot.isStale,
           let angle = member.needleAngle {
            off = Geo.offAxis(angle)
        }
        let sulking = (off ?? 0) > (isSulking ? 150 : 165)
        if sulking != isSulking { isSulking = sulking }
    }

    private func syncAngles() {
        updateSulking()
        if let heading = model.effectiveHeading {
            dialRotation += Geo.shortestDelta(from: dialRotation, to: -heading)
        }
        var updated = needleRotations
        for member in model.members {
            guard let target = member.needleAngle else { continue }
            let current = updated[member.slot] ?? target
            updated[member.slot] = current + Geo.shortestDelta(from: current, to: target)
        }
        withAnimation(.easeOut(duration: 0.25)) {
            needleRotations = updated
        }
    }

    /// Only active when there is no magnetometer: dragging turns "the body".
    private var simulatedHeadingDrag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard model.usesSimulatedHeading else { return }
                let delta = value.translation.width - dragReference
                dragReference = value.translation.width
                model.rotateSimulatedHeading(by: -Double(delta) * 0.5)
            }
            .onEnded { _ in dragReference = 0 }
    }
}

/// First screen when there is no group yet.
struct WelcomeView: View {
    var onJoin: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "location.north.line.fill")
                .font(.system(size: 54))
                .foregroundStyle(.orange)
                .rotationEffect(.degrees(35))
            Text("멀리 있어도\n서로 마주보기")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
            Text("화살표가 그 사람이 있는 쪽을 가리켜요.\n둘이 동시에 서로를 향하면 폰이 함께 울려요.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            VStack(spacing: 12) {
                Button {
                    Task { await model.createGroup() }
                } label: {
                    Text("새로 시작하기").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button(action: onJoin) {
                    Text("받은 코드 입력하기").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button("혼자 먼저 체험해 보기") { model.startDemo() }
                    .font(.subheadline)
                    .padding(.top, 4)
            }
            .controlSize(.large)
            Spacer(minLength: 24)
        }
    }
}
