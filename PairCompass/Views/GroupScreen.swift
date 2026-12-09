import LeeoKit
import SwiftUI
import UIKit

struct GroupScreen: View {

    @Environment(AppModel.self) private var model
    @State private var joinCode = ""
    @State private var isWorking = false
    @State private var confirmLeave = false
    @FocusState private var isCodeFocused: Bool
    @AppStorage(MutualStyle.storageKey) private var mutualStyleRaw = ""

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            Form {
                Section {
                    TextField("이름", text: $model.displayName)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                } header: {
                    Text("내 이름")
                } footer: {
                    Text("상대 화면의 화살표 옆에 이 이름이 보여요.")
                }

                if model.isInGroup {
                    groupSection
                    membersSection
                    invitationSection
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
                        } label: {
                            Label("함께 마주본 날", systemImage: "heart.fill")
                        }
                    }
                } header: {
                    Text("마주본 순간")
                } footer: {
                    Text("둘이 마주보는 순간 화면 전체의 색을 바꿔요.")
                }

                // 의견 보내기 · 리뷰 · Siri와 단축어 · 정책 링크 · 버전 — every app of mine
                // keeps these in the same place, so LeeoKit draws them.
                Section {
                    LeeoSupportSection<PairCompassSpec>()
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

                if case .failed(let message) = model.syncStatus {
                    Section {
                        Text(message).foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("그룹")
            .disabled(isWorking)
            .confirmationDialog("그룹에서 나갈까요?", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("나가기", role: .destructive) {
                    run { await model.leaveGroup() }
                }
            } message: {
                Text("내 위치가 그룹에서 지워져요. 같은 코드로 다시 들어올 수 있어요.")
            }
        }
    }

    // MARK: - Not in a group

    private var startSection: some View {
        Group {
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
                Button("들어가기") {
                    isCodeFocused = false
                    run { await model.joinGroup(code: joinCode) }
                }
                .disabled(!PairingCode.isComplete(joinCode))
            } header: {
                Text("받은 코드로 들어가기")
            }

            Section {
                Button("혼자 먼저 체험해 보기") { model.startDemo() }
            } footer: {
                Text("천 킬로미터 떨어진 가상의 친구와 마주보기를 해 볼 수 있어요. 인터넷을 쓰지 않아요.")
            }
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
                HStack {
                    Text(model.formattedGroupCode)
                        .font(.system(.title2, design: .monospaced).weight(.bold))
                        .textSelection(.enabled)
                    Spacer()
                    ShareLink(item: model.shareMessage) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("코드 보내기")
                }
                Button("코드 새로 만들기") {
                    run { await model.regenerateGroupCode() }
                }
                Button("그룹 나가기", role: .destructive) { confirmLeave = true }
            }
        } header: {
            Text("그룹 코드")
        } footer: {
            if !model.showsDemoBadge {
                Text("최대 4명까지 들어올 수 있어요. 코드를 바꾸면 이전 코드로는 들어올 수 없어요.")
            }
        }
    }

    private var membersSection: some View {
        Section("멤버") {
            HStack {
                Circle().fill(model.myColor).frame(width: 10, height: 10)
                Text(model.myName)
                Text("나").font(.caption).foregroundStyle(.secondary)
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
            }
            if model.members.isEmpty {
                Text("아직 아무도 들어오지 않았어요")
                    .foregroundStyle(.secondary)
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
