import LeeoKit
import SwiftUI
import UIKit

struct GroupScreen: View {

    @Environment(AppModel.self) private var model
    @State private var joinCode = ""
    /// "앱을 더 좋게 만들 기록 보내기" — off until the person turns it on.
    @AppStorage(LeeoImprovementData.key) private var sendsImprovementData = false
    @State private var isWorking = false
    /// 코드로 들어가기가 실패한 횟수 — 코드 칸을 흔든다.
    @State private var joinFailures = 0
    @State private var confirmLeave = false
    /// 코드를 바꾸면 이어진 사람이 끊기므로 먼저 묻는다
    @State private var confirmNewCode = false
    /// The member the owner is about to send out.
    @State private var kickTarget: AppModel.Member?
    @FocusState private var isCodeFocused: Bool
    @AppStorage(MutualStyle.storageKey) private var mutualStyleRaw = ""
    @EnvironmentObject private var pro: LeeoStore
    @State private var paywall: ProFeature?
    @State private var showsAddGroup = false
    @State private var showsInvite = false
    @State private var showsGiftSupport = false
    @State private var showsManageSubscription = false
    @State private var restoreMessage: String?
    @State private var confirmWithdraw = false

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            Form {
                // 요금제와 응원: Pro · 구독 관리 · 개발자 응원하기 · 선물하기 · 구매 복원
                if showsPlans { planSection }

                Section {
                    TextField("이름", text: $model.displayName)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                } header: {
                    Text("내 이름")
                } footer: {
                    Text("상대 화면의 화살표 옆에 이 이름이 보여요.")
                }

                if model.hasGroups, !model.isDemoGroup {
                    groupsSection
                }

                if model.isInGroup {
                    groupSection
                    membersSection
                    if !model.oldBuildMembers.isEmpty {
                        oldBuildSection
                    }
                    MeetupSection(opened: $model.openedMeetup)
                    invitationSection
                    // 둘이 정한 시간에 마주보자는 알림 — 무료 (→ Services/ComebackReminder.swift)
                    Section {
                        ComebackReminderRows(title: "마주볼 시간 알림")
                    } footer: {
                        Text("서로 같은 시간으로 맞춰 두면 함께 알림을 받아요.")
                    }
                } else {
                    startSection
                }

                Section {
                    Picker("화면 색", selection: Binding(
                        get: { MutualStyle(rawValue: mutualStyleRaw) ?? .none },
                        set: { mutualStyleRaw = $0.rawValue }
                    )) {
                        ForEach(MutualStyle.allCases) { style in
                            Text(verbatim: style.title).tag(style)
                        }
                    }
                    NavigationLink {
                        FacedDaysScreen()
                    } label: {
                        LabeledContent {
                            Text("\(model.facedDayCount)일")
                                .leeoRolling(model.facedDayCount)
                        } label: {
                            Label("함께 마주본 날", systemImage: "heart.fill")
                        }
                    }
                    if pro.hasPro {
                        NavigationLink {
                            LooksScreen()
                        } label: {
                            Label("나를 바라본 기록", systemImage: "eye.fill")
                        }
                    } else {
                        Button { paywall = .lookHistory } label: {
                            LabeledContent {
                                ProBadge()
                            } label: {
                                Label("나를 바라본 기록", systemImage: "eye.fill")
                            }
                        }
                        .tint(.primary)
                    }
                } header: {
                    Text("마주본 순간")
                } footer: {
                    Text("둘이 마주보는 순간 화면 전체의 색을 바꿔요.")
                }

                // 의견 보내기 · 리뷰 · Siri와 단축어 · 정책 링크 · 버전 — every app of mine
                // keeps these in the same place, so LeeoKit draws them.
                Section {
                    // LeeoKit's data screen says the daily "opened" mark is always sent.
                    // Not true here, so its row is off and the switch sits below, in our words.
                    LeeoSupportSection<PairCompassSpec>(showDataPromise: false)
                    LeeoShareAppLink<PairCompassSpec>()
                    NavigationLink(LeeoRoadmapText.entry) { RoadmapScreen() }
                } header: {
                    Text("지원")
                }

                Section {
                    Label("정확한 위치는 보내지 않아요. 평소엔 약 500m 단위로 흐린 위치만 보내고, 그룹 사람이 2km 안에 있을 때만 약 25m 단위로 보내요.", systemImage: "lock.fill")
                    Label("끄거나 그룹을 나가면 내 위치를 바로 지워요.", systemImage: "trash")
                    Label("가입도 계정도 없어요. 코드를 아는 사람만 그룹에 들어와요.", systemImage: "key.fill")
                } header: {
                    Text("개인정보")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)

                locationSection

                // Consent first: off until the person turns it on (→ PairCompassApp.init).
                Section {
                    Toggle("앱을 더 좋게 만들 기록 보내기", isOn: $sendsImprovementData)
                } footer: {
                    Text("켜면 앱을 연 날, 앱 버전 · 기기 종류 · 언어, 앱이 멈추거나 오류가 났을 때의 기록을 개발자에게 보내요. 위치 · 이름 · 그룹은 들어가지 않고 누가 보냈는지도 알 수 없어요. 꺼 두면 아무것도 보내지 않아요.")
                }

                if case .failed(let message) = model.syncStatus {
                    Section {
                        Text(message).foregroundStyle(.orange)
                    }
                }
            }
            // 피사계 심도: 시트가 뜬 동안 뒤의 설정 목록이 물러난다 (→ LeeoCamera)
            .leeoDepth(showsInvite || showsAddGroup || showsGiftSupport || paywall != nil)
            .navigationTitle("그룹")
            .disabled(isWorking)
            .proPaywall($paywall, store: pro)
            .sheet(isPresented: $showsInvite) { InviteShareSheet() }
            .sheet(isPresented: $showsAddGroup) { addGroupSheet }
            // 초대 링크로 왔지만 다른 그룹에 이미 있어 Pro 가 필요할 때: 코드를 채워 둔다.
            .onChange(of: model.invitedCode, initial: true) { _, code in
                guard let code else { return }
                model.invitedCode = nil
                joinCode = code
                if pro.hasPro { showsAddGroup = true } else { paywall = .moreGroups }
            }
            .sheet(isPresented: $showsGiftSupport) {
                NavigationStack {
                    LeeoFeedbackView<PairCompassSpec>(initialType: .bug, extraInfo: pro.gifts.flatMap(\.supportLines))
                }
            }
            .manageSubscriptionsSheet(isPresented: $showsManageSubscription)
            .alert(restoreMessage ?? "", isPresented: Binding(get: { restoreMessage != nil },
                                                              set: { if !$0 { restoreMessage = nil } })) {
                Button("확인", role: .cancel) {}
            }
            .confirmationDialog(model.isDemoGroup ? "체험을 끝낼까요?" : "이 그룹에서 나갈까요?",
                                isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("나가기", role: .destructive) {
                    run { await model.leaveGroup() }
                }
            } message: {
                if !model.isDemoGroup {
                    Text(model.isAloneInGroup
                         ? "내 위치가 지워지고 이 코드는 더 쓸 수 없어요. 다른 그룹은 그대로예요."
                         : "내 위치가 이 그룹에서 지워져요. 같은 코드로 다시 들어올 수 있어요. 다른 그룹은 그대로예요.")
                }
            }
            .confirmationDialog(kickTarget.map { String(localized: "\($0.name)님을 내보낼까요?") } ?? "",
                                isPresented: Binding(get: { kickTarget != nil },
                                                     set: { if !$0 { kickTarget = nil } }),
                                titleVisibility: .visible,
                                presenting: kickTarget) { member in
                Button("내보내기", role: .destructive) {
                    run { await model.kick(member) }
                }
            } message: { member in
                Text(kickMessage(for: member))
            }
        }
    }

    private func kickMessage(for member: AppModel.Member) -> String {
        let next = model.kickCount(for: member) + 1
        if next >= GroupKick.banAfter {
            return String(localized: "이번이 세 번째예요. 이 그룹에 다시 들어올 수 없게 돼요.")
        }
        return String(localized: "코드로 다시 들어올 수 있어요. 세 번 내보내면 다시 들어올 수 없어요. 이번이 \(next)번째예요.")
    }

    // MARK: - 위치 동의와 제공 내역

    private var locationSection: some View {
        Section {
            NavigationLink("위치기반서비스 이용약관") { LocationTermsScreen() }
            if model.ledger.consent != nil {
                NavigationLink("내 위치 제공 내역") { ProvisionLogScreen() }
                Button("위치 동의 철회", role: .destructive) { confirmWithdraw = true }
                    .confirmationDialog("위치 동의를 철회할까요?", isPresented: $confirmWithdraw, titleVisibility: .visible) {
                        Button("철회하기", role: .destructive) {
                            run { await model.withdrawLocationConsent() }
                        }
                    } message: {
                        Text("방향 나누기가 꺼지고 내 위치와 제공 내역을 지워요. 그룹과 약속은 그대로예요. 다시 켜면 동의를 새로 물어봐요.")
                    }
            }
        } header: {
            Text("위치 동의")
        }
    }

    // MARK: - Not in a group

    private var startSection: some View {
        Group {
            createAndJoinSections

            Section {
                Button("혼자 먼저 체험해 보기") { model.startDemo() }
            } footer: {
                Text("천 킬로미터 떨어진 가상의 친구와 마주보기를 해 볼 수 있어요. 인터넷을 쓰지 않아요.")
            }
        }
    }

    @ViewBuilder
    private var createAndJoinSections: some View {
            Section {
                Button {
                    run { await model.createGroup() }
                } label: {
                    Label("새 그룹 만들기", systemImage: "plus.circle.fill")
                }
            } footer: {
                Text("코드가 하나 생겨요. 그 코드를 마주볼 사람에게 보내 주세요.")
            }

            Section {
                HStack(spacing: 10) {
                    CodeField(code: $joinCode, isFocused: $isCodeFocused)
                    // The code usually arrives in a message, so one tap takes
                    // it from the clipboard — dashes, spaces and all.
                    PasteButton(payloadType: String.self) { strings in
                        joinCode = PairingCode.sanitize(strings.first ?? "")
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                }
                .leeoShake(trigger: joinFailures)
                Button("들어가기") {
                    isCodeFocused = false
                    run {
                        await model.joinGroup(code: joinCode)
                        if case .failed = model.syncStatus { joinFailures += 1 }
                    }
                }
                .disabled(!PairingCode.isComplete(joinCode))
            } header: {
                Text("받은 코드로 들어가기")
            }
    }

    // MARK: - Several groups

    /// Every group I am in; tapping one puts it on the compass.
    private var groupsSection: some View {
        Section {
            ForEach(model.memberships) { membership in
                Button {
                    run { await model.switchGroup(to: membership.code) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: membership.code == model.groupCode ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(membership.code == model.groupCode ? Color.orange : Color.secondary)
                        Text(membership.title)
                            .foregroundStyle(Color.primary)
                            .lineLimit(2).minimumScaleFactor(0.7)
                        Spacer()
                        Text(PairingCode.formatted(membership.code))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Button {
                if model.needsProForAnotherGroup, !pro.hasPro {
                    paywall = .moreGroups
                } else {
                    joinCode = ""
                    showsAddGroup = true
                }
            } label: {
                LabeledContent {
                    if model.needsProForAnotherGroup, !pro.hasPro { ProBadge() }
                } label: {
                    Label("그룹 더하기", systemImage: "plus.circle.fill")
                }
            }
            .tint(.primary)
        } header: {
            Text("내 그룹")
        } footer: {
            Text("나침반에는 고른 그룹이 보여요. 다른 그룹에도 내 방향은 계속 나눠요.")
        }
    }

    private var addGroupSheet: some View {
        NavigationStack {
            Form { createAndJoinSections }
                .navigationTitle("그룹 더하기")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("닫기") { showsAddGroup = false }
                    }
                }
                .disabled(isWorking)
                .onChange(of: model.groupCode) { _, _ in showsAddGroup = false }
        }
    }

    // MARK: - 요금제와 응원

    /// Nothing to show before the App Store has products to sell, unless I
    /// already own something to manage.
    private var showsPlans: Bool {
        #if DEBUG
        return true
        #else
        return ProAccess.isSelling(pro) || pro.hasPro
        #endif
    }

    private var planSection: some View {
        Section {
            // 산 사람은 이 자리에서 내 회원 카드로, 무료면 Pro 화면으로 간다
            if pro.hasPro {
                LeeoMemberCardRow<PairCompassSpec>(.pairCompassPro) {
                    ProGate(feature: .lookHistory, store: pro)
                }
            } else {
                Button { paywall = .lookHistory } label: {
                    LabeledContent {
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    } label: {
                        Label("서로나침반 Pro", systemImage: "crown.fill")
                    }
                }
                .tint(.primary)
            }

            if pro.purchasedProductIDs.contains(ProAccess.yearlyID) {
                Button { showsManageSubscription = true } label: {
                    Label("구독 관리", systemImage: "calendar.badge.clock")
                }
            }
            if let tipJar = pro.tipJar {
                LeeoTipJarLink<PairCompassSpec>(tipJar: tipJar)
            }
            if let gift = pro.gift, let last = pro.gifts.last {
                GiftRows(gift: gift, last: last, gifts: pro.gifts, hasPro: pro.hasPro) { showsGiftSupport = true }
            }
            if !pro.hasPro {
                Button {
                    Task {
                        await pro.restore()
                        await ProAccess.sync(pro)
                        restoreMessage = pro.hasPro
                            ? String(localized: "구매를 복원했어요.")
                            : String(localized: "복원할 구매가 없어요.")
                    }
                } label: {
                    HStack {
                        Label("구매 복원", systemImage: "arrow.clockwise")
                        Spacer()
                        if pro.isRestoring { ProgressView() }
                    }
                }
                .disabled(pro.isRestoring)
            }
        } header: {
            Text(LeeoTipText.planSection)
        } footer: {
            Text("나침반과 마주보기, 마주본 날은 언제나 무료예요. 응원은 아무것도 잠그거나 열지 않아요.")
        }
    }

    // MARK: - In a group

    private var groupSection: some View {
        Section {
            if model.showsDemoBadge {
                Label("체험 중이에요", systemImage: "sparkles")
                Button("체험 끝내기") {
                    run { await model.leaveGroup() }
                }
            } else {
                TextField(model.currentMembership?.defaultTitle ?? model.groupTitle,
                          text: Binding(get: { model.groupName }, set: { model.groupName = $0 }))
                    .submitLabel(.done)
                    .accessibilityLabel("그룹 이름")
                HStack {
                    Text(model.formattedGroupCode)
                        .font(.system(.title2, design: .monospaced).weight(.bold))
                        .textSelection(.enabled)
                    Spacer()
                    Button { showsInvite = true } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("코드 보내기")
                }
                Button("코드 새로 만들기") { confirmNewCode = true }
                    .confirmationDialog("코드를 새로 만들까요?",
                                        isPresented: $confirmNewCode, titleVisibility: .visible) {
                        Button("새 코드 만들기", role: .destructive) {
                            run { await model.regenerateGroupCode() }
                        }
                    } message: {
                        Text(model.isAloneInGroup
                             ? "지금 코드는 더 쓸 수 없어요. 이미 보냈다면 새 코드를 다시 보내 주세요."
                             : "지금 코드로 이어진 사람과 연결이 끊겨요. 다시 마주보려면 새 코드를 보내 주세요.")
                    }
                Button("그룹 나가기", role: .destructive) { confirmLeave = true }
            }
        } header: {
            Text(model.showsDemoBadge ? "그룹 코드" : "그룹 이름과 코드")
        } footer: {
            if !model.showsDemoBadge {
                Text("이름은 이 폰에서만 보여요. 최대 4명까지 들어올 수 있어요. 코드를 바꾸면 이전 코드로는 들어올 수 없어요.")
            }
        }
    }

    /// Someone here is on a build that can swap names. Only they can fix it,
    /// and the app cannot reach them — the people next to them can.
    private var oldBuildSection: some View {
        Section {
            Text("\(model.oldBuildNames)님은 예전 버전의 서로나침반을 쓰고 있어요. 예전 버전에서는 멤버 이름이 서로 바뀌어 보일 수 있어요.")
            ShareLink(item: model.updateRequestMessage) {
                Label("업데이트 링크 보내기", systemImage: "square.and.arrow.up")
            }
        } header: {
            Text("업데이트가 필요해요")
        }
    }

    private var membersSection: some View {
        Section {
            HStack {
                Circle().fill(model.myColor).frame(width: 10, height: 10)
                Text(model.myName)
                Text("나").font(.caption).foregroundStyle(.secondary)
                if model.isOwner {
                    Text("방장").font(.caption.weight(.semibold)).foregroundStyle(model.myColor)
                }
                Spacer()
            }
            ForEach(model.members) { member in
                Button {
                    model.focusedSlot = member.slot
                } label: {
                    HStack {
                        Circle().fill(member.color).frame(width: 10, height: 10)
                        Text(member.name).foregroundStyle(Color.primary)
                        Spacer()
                        if member.isFacingMe {
                            Label("나를 보는 중", systemImage: "eye.fill")
                                .font(.caption)
                                .foregroundStyle(member.color)
                        } else if member.snapshot.isStale {
                            Text(member.snapshot.updatedAt, format: .relative(presentation: .named))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let distance = member.distance {
                            Text(Geo.formattedDistance(distance))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions {
                    if model.isOwner {
                        Button("내보내기", role: .destructive) { kickTarget = member }
                    }
                }
                .contextMenu {
                    if model.isOwner {
                        Button("내보내기", systemImage: "person.fill.xmark", role: .destructive) {
                            kickTarget = member
                        }
                    }
                }
            }
            if model.members.isEmpty {
                Text("아직 아무도 들어오지 않았어요")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("멤버")
        } footer: {
            if model.isOwner, !model.members.isEmpty {
                Text("그룹을 만든 사람은 멤버를 왼쪽으로 밀어 내보낼 수 있어요.")
            }
        }
    }

    private var invitationSection: some View {
        Section {
            if model.canReceivePokes {
                Label("마주보자는 알림을 받을 수 있어요", systemImage: "bell.badge.fill")
                    .foregroundStyle(.green)
            } else if model.push.authorizationStatus == .denied {
                Button("설정에서 알림 켜기") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } else {
                Button("마주보자는 알림 받기") {
                    run { await model.enablePokes() }
                }
            }
            if let error = model.pokeError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
        } header: {
            Text("알림")
        } footer: {
            Text("상대가 \"마주보자\"를 누르면 앱이 닫혀 있어도 알려 드려요. 무음이나 집중 모드에서는 소리가 나지 않을 수 있어요.")
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        isWorking = true
        Task {
            await work()
            isWorking = false
        }
    }
}

/// A small "Pro" tag on rows that open the paywall.
struct ProBadge: View {
    var body: some View {
        Text(verbatim: "Pro")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.orange.opacity(0.2)))
            .foregroundStyle(.orange)
    }
}

/// Send Pro as a gift, or redeem one. Only shown once the gift product has
/// come from the App Store. 보내는 선물은 평생과 1년 구독을 한 화면에서 고른다
/// (`LeeoGiftPickerView`). 상품은 적힌 순서대로 오므로 첫 선물과 마지막 선물을 지켜본다.
private struct GiftRows: View {
    @ObservedObject var gift: LeeoGiftStore
    @ObservedObject var last: LeeoGiftStore
    let gifts: [LeeoGiftStore]
    let hasPro: Bool
    let onContactSupport: () -> Void

    /// 보낼 수 있는 선물, 짧은 것부터: 1년 · 평생. 처음 골라 둔 줄은 맨 끝이다.
    private var senders: [LeeoGiftStore] {
        let terms: [LeeoGiftTerm] = [.month, .year, .lifetime]
        return gifts
            .filter { $0.isAvailable || $0.pendingCount > 0 || !$0.sentGifts.isEmpty }
            .sorted { (terms.firstIndex(of: $0.config.term) ?? 0) < (terms.firstIndex(of: $1.config.term) ?? 0) }
    }

    var body: some View {
        let senders = self.senders
        if !senders.isEmpty || gift.redeemed != nil {
            if !senders.isEmpty {
                NavigationLink {
                    LeeoGiftPickerView<PairCompassSpec>(gifts: senders, showsRedeemLink: false, onContactSupport: onContactSupport)
                } label: {
                    Label(LeeoGiftText.sendEntry, systemImage: "gift.fill")
                }
            }
            if !hasPro || gift.redeemed != nil {
                NavigationLink {
                    LeeoGiftRedeemView<PairCompassSpec>(gift: gift, onContactSupport: onContactSupport)
                } label: {
                    Label(LeeoGiftText.redeemEntry, systemImage: "giftcard")
                }
            }
        }
    }
}

/// Eight boxes, four and four — the shape of the code itself, so it is plain
/// how much is left to type. One invisible text field underneath does the
/// typing; the boxes only show what it holds.
private struct CodeField: View {

    /// Always sanitized: uppercase, valid characters only, at most eight.
    @Binding var code: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        ZStack {
            TextField("", text: $code)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .focused(isFocused)
                .tint(.clear)
                .foregroundStyle(.clear)
                .accessibilityLabel("코드 8자리")
                .onChange(of: code) { _, value in
                    let clean = PairingCode.sanitize(value)
                    if clean != value { code = clean }
                }

            HStack(spacing: 5) {
                ForEach(0..<PairingCode.length, id: \.self) { index in
                    if index == PairingCode.length / 2 {
                        Capsule()
                            .fill(.tertiary)
                            .frame(width: 8, height: 2)
                    }
                    box(at: index)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { isFocused.wrappedValue = true }
            .accessibilityHidden(true)
        }
    }

    private func box(at index: Int) -> some View {
        let characters = Array(code)
        // The box being typed into; the last one once the code is full.
        let isActive = isFocused.wrappedValue
            && index == min(characters.count, PairingCode.length - 1)

        return RoundedRectangle(cornerRadius: 9)
            .fill(Color.primary.opacity(0.07))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(isActive ? Color.orange : Color.primary.opacity(0.12),
                                  lineWidth: isActive ? 2 : 1)
            )
            .overlay(
                Text(index < characters.count ? String(characters[index]) : "")
                    .font(.system(.title3, design: .monospaced).weight(.bold))
                    .minimumScaleFactor(0.6)
            )
            .frame(maxWidth: 38)
            .frame(height: 46)
            .animation(.easeOut(duration: 0.12), value: isActive)
    }
}
