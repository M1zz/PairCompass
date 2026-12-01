import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct GroupScreen: View {

    @Environment(AppModel.self) private var model
    @State private var codeInput = ""
    @State private var showLeaveAlert = false
    @State private var showRegenerateAlert = false
    @State private var didCopy = false
    @State private var isWorking = false
    @FocusState private var isEditingCode: Bool

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            Form {
                if model.isInGroup {
                    groupCodeSection(model: model)
                    membersSection(model: model)
                    floorSection
                    mySharingSection(model: model)
                } else {
                    joinSection(model: model)
                }
                if model.isInGroup {
                    pokeSection(model: model)
                }
                demoSection(model: model)
                precisionSection
                privacySection
            }
            .navigationTitle("그룹")
            .scrollDismissesKeyboard(.interactively)
            .alert("그룹에서 나갈까요?", isPresented: $showLeaveAlert) {
                Button("취소", role: .cancel) {}
                Button("나가기", role: .destructive) {
                    Task { await model.leaveGroup(); codeInput = "" }
                }
            } message: {
                Text("내 위치는 즉시 삭제되고, 다른 사람 화면에서 내 화살표가 사라집니다.")
            }
            .alert("새 코드를 만들까요?", isPresented: $showRegenerateAlert) {
                Button("취소", role: .cancel) {}
                Button("새로 만들기", role: .destructive) {
                    Task { await model.regenerateGroupCode() }
                }
            } message: {
                Text("기존 코드는 즉시 쓸 수 없게 되고, 모두가 새 코드를 다시 입력해야 합니다.")
            }
        }
    }

    // MARK: - Not in a group yet

    private func joinSection(model: AppModel) -> some View {
        Section {
            Button {
                Task { isWorking = true; await model.createGroup(); isWorking = false }
            } label: {
                Label("새 그룹 만들기", systemImage: "person.3.sequence.fill")
            }
            .disabled(isWorking)

            HStack {
                TextField("코드로 참여: ABCD-EFGH", text: $codeInput)
                    .font(.system(.title3, design: .monospaced))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($isEditingCode)
                    .onChange(of: codeInput) { _, newValue in
                        let display = PairingCode.formatted(PairingCode.sanitize(newValue))
                        if display != newValue { codeInput = display }
                    }

                if !codeInput.isEmpty {
                    Button {
                        codeInput = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button("참여하기") {
                isEditingCode = false
                Task { isWorking = true; await model.joinGroup(code: codeInput); isWorking = false }
            }
            .disabled(isWorking || !PairingCode.isComplete(PairingCode.sanitize(codeInput)))

            if case .failed(let message) = model.syncStatus {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("그룹")
        } footer: {
            Text("한 그룹은 최대 4명입니다. 먼저 만든 사람이 코드를 알려주면 나머지가 같은 코드로 들어옵니다.")
        }
    }

    // MARK: - In a group

    private func groupCodeSection(model: AppModel) -> some View {
        Section {
            VStack(spacing: 14) {
                Text(model.formattedGroupCode)
                    .font(.system(size: 38, weight: .bold, design: .monospaced))
                    .kerning(2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)

                HStack(spacing: 12) {
                    Button {
                        copyCode(model.formattedGroupCode)
                    } label: {
                        Label(didCopy ? "복사됨" : "복사", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    ShareLink(item: model.shareMessage) {
                        Label("전달", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.vertical, 4)

            LabeledContent("내 화살표 색") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(model.myColor)
                        .frame(width: 14, height: 14)
                    Text("\(GroupSlot.name(for: model.mySlot)) · \(model.mySlot)번")
                        .foregroundStyle(.secondary)
                }
            }

            Button("새 코드 만들기", role: .destructive) { showRegenerateAlert = true }
            Button("그룹 나가기", role: .destructive) { showLeaveAlert = true }
        } header: {
            Text("그룹 코드")
        } footer: {
            Text("이 코드를 아는 사람은 그룹에 들어와 서로의 위치를 볼 수 있습니다.")
        }
    }

    private func membersSection(model: AppModel) -> some View {
        Section {
            // My own seat first, so the colour-to-person mapping is visible in
            // one place instead of having to be inferred from the arrows.
            HStack(spacing: 12) {
                Circle()
                    .fill(model.myColor)
                    .frame(width: 14, height: 14)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(model.displayName.isEmpty ? "나" : model.displayName) (나)")
                    Text("\(GroupSlot.name(for: model.mySlot)) · \(model.mySlot)번 좌석")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text(model.isSharing ? "공유 중" : "중지됨")
                    .font(.caption)
                    .foregroundStyle(model.isSharing ? .green : .secondary)
            }

            ForEach(model.members) { member in
                Button {
                    model.focusedSlot = model.focusedSlot == member.slot ? nil : member.slot
                } label: {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(member.color)
                            .frame(width: 14, height: 14)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(member.name)
                                .foregroundStyle(.primary)
                            Text(statusText(for: member))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            if let distance = member.bestDistance {
                                Text("\(Geo.formattedDistance(distance))\(Geo.distanceUnit(distance))")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            if let height = member.height {
                                Label(height.label, systemImage: height.symbolName)
                                    .font(.caption2)
                                    .foregroundStyle(height.isSameLevel ? .secondary : member.color)
                            }
                        }

                        if model.focusedSlot == member.slot {
                            Image(systemName: "pin.fill")
                                .font(.caption)
                                .foregroundStyle(member.color)
                        }
                    }
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .leading) {
                    Button {
                        model.calibrateHeight(with: member.slot)
                    } label: {
                        Label("높이 맞추기", systemImage: "arrow.up.and.down.circle")
                    }
                    .tint(member.color)
                }
                .swipeActions(edge: .trailing) {
                    Button {
                        Task { await model.sendPoke(to: member.slot) }
                    } label: {
                        Label("콕 찌르기", systemImage: "hand.tap.fill")
                    }
                    .tint(.orange)
                    .disabled(!model.canPoke(slot: member.slot))
                }
            }

            if model.members.isEmpty {
                Text("아직 아무도 없습니다. 코드를 전달해 보세요.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("멤버 \(model.members.count + 1)/\(GroupSlot.capacity)")
        } footer: {
            Text("탭하면 그 사람을 나침반에 고정합니다. 고정하지 않으면 가장 가까운 사람을 따라갑니다. 옆으로 밀면 '높이 맞추기'가 나오는데, 나란히 서 있을 때 한 번 눌러 두면 층 판정이 정확해집니다.")
        }
    }

    private var floorSection: some View {
        Section {
            Label(floorAvailabilityText, systemImage: model.canCompareFloors ? "building.2" : "exclamationmark.circle")

            ForEach(model.members) { member in
                if let height = member.height {
                    LabeledContent(member.name) {
                        HStack(spacing: 6) {
                            Text(height.label)
                                .foregroundStyle(height.isSameLevel ? .secondary : member.color)
                            Text(height.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text("층 감지")
        } footer: {
            Text("기압으로 높이 차이를 잽니다. GPS 고도는 오차가 10~50m라 층 구분에 쓸 수 없지만, 기압계는 10cm까지 잡아냅니다. 다만 기기마다 고유 편차가 있어서, 두 사람이 2.5m 안으로 붙었을 때(UWB 기준) 자동으로 보정하거나 멤버 목록에서 '높이 맞추기'를 한 번 눌러야 정확해집니다. 층 수는 한 층을 \(String(format: "%.1f", HeightRelation.assumedFloorHeight))m로 가정한 추정치이고, 실제 높이 차이(m)도 같이 보여 줍니다.")
        }
    }

    private var floorAvailabilityText: String {
        if !model.canCompareFloors {
            return "이 기기에는 기압계가 없어 층을 구분할 수 없습니다"
        }
        if model.altitude.isDenied {
            return "설정 ▸ 동작 및 피트니스를 허용하면 층을 구분할 수 있습니다"
        }
        return "기압계로 서로의 높이를 비교하고 있습니다"
    }

    private func mySharingSection(model: AppModel) -> some View {
        @Bindable var model = model
        return Section {
            Toggle("내 위치 공유", isOn: $model.isSharing)

            LabeledContent("표시 이름") {
                TextField("이름", text: $model.displayName)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
            }

            LabeledContent("마지막 전송") {
                Text(model.lastPublishAt.map { Geo.freshnessLabel(for: $0) } ?? "아직 없음")
                    .foregroundStyle(.secondary)
            }

            if model.isSharing && !model.isDemoMode {
                LabeledContent("갱신 주기") {
                    Text("\(Int(model.pollInterval))초")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        } header: {
            Text("내 위치")
        } footer: {
            Text(dataFootnote(model: model))
        }
    }

    private func dataFootnote(model: AppModel) -> String {
        guard model.isSharing else {
            return "공유를 끄면 서버에 저장된 내 위치가 즉시 삭제됩니다."
        }
        if model.isDemoMode {
            return "데모 모드에서는 네트워크를 전혀 쓰지 않습니다. 모든 값이 기기 안에서 만들어집니다."
        }
        let megabytes = String(format: "%.1f", model.estimatedHourlyMegabytes)
        return """
        앱이 열려 있는 동안 iCloud를 통해 위치를 주고받습니다. \
        Wi-Fi가 없으면 셀룰러 데이터를 쓰고, 지금 주기(\(Int(model.pollInterval))초)로는 \
        시간당 약 \(megabytes)MB 정도입니다. \
        멀리 떨어져 있거나 근거리 UWB로 연결되면 주기를 자동으로 늘려 데이터를 아낍니다.
        """
    }

    // MARK: - Demo

    private func demoSection(model: AppModel) -> some View {
        @Bindable var model = model
        return Section {
            Toggle("데모 모드", isOn: $model.isDemoMode)

            if model.isDemoMode {
                Stepper("그룹 인원 \(model.demoMemberCount)명", value: $model.demoMemberCount, in: 2...4)

                Picker("가상 멤버의 움직임", selection: $model.demoScenario) {
                    ForEach(DemoScenario.allCases) { scenario in
                        Label(scenario.title, systemImage: scenario.symbolName)
                            .tag(scenario)
                    }
                }

                Text(model.demoScenario.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if model.isDemoGroup {
                    Button("데모 끝내기", role: .destructive) {
                        model.stopDemo()
                        codeInput = ""
                    }
                } else {
                    Button {
                        model.startDemo()
                    } label: {
                        Label("가상 그룹 체험 시작", systemImage: "wand.and.stars")
                    }
                }
            }
        } header: {
            Text("데모")
        } footer: {
            Text(model.isDemoMode
                 ? "가상 멤버가 내 주변을 움직입니다. 위치 권한이나 iCloud 없이도 동작하고, 5m 안으로 들어오면 근거리 화면까지 그대로 체험할 수 있습니다."
                 : "실제 CloudKit으로 동기화 중입니다. 모든 기기가 iCloud에 로그인되어 있어야 합니다.")
        }
    }

    // MARK: - Static info

    /// 콕 찌르기 is the one feature that reaches somebody whose app is closed,
    /// so it is also the one that needs a permission the rest of the app does
    /// not — asked for here, in context, rather than on first launch.
    private func pokeSection(model: AppModel) -> some View {
        Section {
            if model.canReceivePokes {
                Label("콕 찌르기를 받을 수 있습니다", systemImage: "bell.badge")
                    .foregroundStyle(.green)
            } else if model.push.isAuthorized {
                Label("알림은 허용됐지만 아직 등록 중입니다", systemImage: "clock")
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    Task { await model.enablePokes() }
                } label: {
                    Label("알림 켜고 콕 찌르기 받기", systemImage: "bell")
                }
            }

            if let error = model.pokeError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.footnote)
            }

            if model.isDemoMode {
                Label("데모에서는 3초 뒤 상대가 찌른 것처럼 알림이 돌아옵니다",
                      systemImage: "theatermasks")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("콕 찌르기")
        } footer: {
            Text("멤버를 왼쪽으로 밀거나, 나침반 화면에서 거리 아래에 뜨는 버튼을 누르면 그 사람 폰에 알림이 뜹니다 — 앱이 꺼져 있어도 갑니다. 신호가 끊긴 사람은 나침반 위쪽 이름표를 탭해 고정한 뒤 찌르거나, 여기 목록에서 밀면 됩니다. 거리와는 상관없습니다. 인터넷을 타는 메시지라서 바로 옆이든 다른 도시든 똑같이 도착합니다. 한 사람당 1분에 한 번만 보낼 수 있고, 받는 쪽도 앱을 한 번은 열어 이 그룹에 들어와 있어야 합니다. 무음이나 집중 모드는 뚫지 못하니 급한 연락에는 쓰지 마세요.")
        }
    }

    private var precisionSection: some View {
        Section {
            Label(model.ranging.isSupported
                  ? "이 기기는 UWB 정밀 찾기를 지원합니다"
                  : "이 기기에는 UWB 칩이 없어 GPS로만 안내합니다",
                  systemImage: model.ranging.isSupported ? "dot.radiowaves.left.and.right" : "location.circle")

            if model.ranging.isSupported && !model.ranging.supportsDirection {
                Label("이 기기는 UWB 거리만 재고 방향은 재지 못합니다",
                      systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            }

            if model.ranging.supportsExtendedDistance {
                Label("확장 거리 측정 지원 — 멀리 있을 때만 켜집니다 (거리만, 방향 없음)",
                      systemImage: "arrow.left.and.right")
            }

            // The field-test panel. Without this, "왜 화살표가 안 뜨지" has no
            // answer on a real device: every interesting state is invisible.
            ForEach(model.members) { member in
                if let link = model.ranging.diagnostics[member.slot] {
                    uwbLinkRow(member: member, link: link)
                }
            }

            if let reason = model.beacons.unavailableReason {
                Label(reason, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            } else {
                Label(model.beacons.isAdvertising
                      ? "블루투스 거리 보조가 켜져 있습니다"
                      : "블루투스 거리 보조 대기 중",
                      systemImage: "wave.3.right")
            }
        } header: {
            Text("근거리 정밀 찾기")
        } footer: {
            Text("멀리 있을 때는 GPS로 방향과 거리를 계산하고, 가까워지면 UWB(초광대역) 신호로 바꿔 cm 단위 거리와 방향을 보여 줍니다. UWB는 iPhone 11 이후 모델끼리 동작합니다. 확장 거리 측정(iPhone 15 Pro 이후)은 훨씬 멀리까지 닿지만 거리만 알려 주고 방향은 주지 않기 때문에, 60m 밖에서만 켜고 40m 안으로 들어오면 방향이 나오는 일반 모드로 되돌립니다. 방향은 폰 뒷면이 향하는 쪽 좌우 약 60° 안에서만 잡히니, 화살표가 없으면 폰을 천천히 돌려 보세요. UWB가 없는 기기끼리는 블루투스로 거리만 대략 잽니다 — 방향은 알 수 없고 몸이나 벽에 가려지면 값이 크게 흔들립니다. 세 방식 모두 두 기기 모두 앱이 켜져 있어야 합니다.")
        }
    }

    /// One line per peer link: what the radio is doing, and why there is or is
    /// not an arrow. Written for a field test, where nothing else is visible.
    private func uwbLinkRow(member: AppModel.Member,
                            link: NearbyRangingService.LinkDiagnostics) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Circle()
                    .fill(member.color)
                    .frame(width: 8, height: 8)
                Text(member.name)
                Spacer()
                Text(link.mode == .extended ? "확장 거리" : "정밀")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(Self.linkStateText(link))
                .font(.caption)
                .foregroundStyle(Self.linkStateColor(link))
            if let error = link.lastError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
    }

    private static func linkStateText(_ link: NearbyRangingService.LinkDiagnostics) -> String {
        switch link.state {
        case .idle:
            return "대기 중"
        case .waitingForToken:
            return "상대의 UWB 토큰을 기다리는 중 — 최대 1분쯤 걸립니다"
        case .connecting:
            return "연결 중"
        case .ranging(let hasDirection):
            if hasDirection { return "거리와 방향을 재고 있습니다" }
            // The distinction that cost a field test to find: extended mode
            // never reports direction, so this is not a "point it that way" hint.
            return link.mode == .extended
                ? "거리만 재는 중 — 확장 거리 모드에는 방향이 없습니다"
                : "거리만 재는 중 — 폰 뒷면을 상대 쪽으로 돌려 보세요"
        case .lost(let reason):
            return reason
        }
    }

    private static func linkStateColor(_ link: NearbyRangingService.LinkDiagnostics) -> Color {
        switch link.state {
        case .ranging(let hasDirection):
            return hasDirection ? .green : .orange
        case .lost:
            return .orange
        default:
            return .secondary
        }
    }

    private var privacySection: some View {
        Section {
            Label("위치는 코드를 아는 사람만 볼 수 있습니다", systemImage: "lock")
            Label("공유를 끄면 저장된 위치가 삭제됩니다", systemImage: "trash")
            Label("이동 경로는 저장하지 않습니다", systemImage: "map")
        } header: {
            Text("개인정보")
        }
        .font(.footnote)
    }

    // MARK: - Helpers

    private func statusText(for member: AppModel.Member) -> String {
        let seat = "\(GroupSlot.name(for: member.slot)) · \(member.slot)번 좌석"
        if member.snapshot.isExpired {
            return "신호 끊김 · \(seat)"
        }
        if member.isPrecise {
            return "정밀 신호 · \(seat)"
        }
        if let beacon = member.beacon, member.isBluetoothRanged {
            return "블루투스 · \(beacon.label) · \(seat)"
        }
        let freshness = Geo.freshnessLabel(for: member.snapshot.updatedAt)
        return member.snapshot.isStale
            ? "\(freshness) (오래됨) · \(seat)"
            : "\(freshness) · \(seat)"
    }

    private func copyCode(_ code: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = code
        #endif
        didCopy = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}

#Preview {
    GroupScreen()
        .environment(AppModel())
        .preferredColorScheme(.dark)
}
