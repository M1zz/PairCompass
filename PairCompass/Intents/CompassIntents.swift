import AppIntents
import CoreLocation
import Foundation

// Siri · 단축어 — 앱을 열지 않고 답한다.
// "서로나침반에서 지수 어느 쪽이야" → 방향 · 거리(km, Double). 위치는 앱과 똑같이 흐려진 값이다 (멀리선 약 500 m, 가까우면 약 25 m).
// "서로나침반에서 지수한테 마주보자 보내줘" → 앱의 마주보자 버튼과 같은 일(1분 쉬는 시간도 같다).
// "서로나침반 우리 며칠 마주봤어" → 마주본 날 수(Int).
// "서로나침반에서 지수 쪽 보여줘" → 나침반을 그 사람에게 맞춰 연다.

// MARK: - 그룹 사람

struct CompassMemberEntity: AppEntity {
    /// memberID — 자리(slot)는 바뀔 수 있어도 사람은 같다
    var id: String
    var slot: Int
    var name: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "그룹 사람"
    static let defaultQuery = CompassMemberQuery()

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    @MainActor
    init(_ known: AppModel.KnownMember) {
        id = known.memberID
        slot = known.slot
        name = known.name.isEmpty ? String(localized: "친구") : known.name
    }
}

/// 이 그룹에서 만난 사람(지금 위치를 나누지 않는 사람 포함). 체험 그룹의 상상 친구는 내놓지 않는다.
struct CompassMemberQuery: EntityStringQuery {
    @MainActor
    private func all() -> [CompassMemberEntity] {
        let model = AppModel.shared
        guard model.isInGroup, !model.isDemoMode else { return [] }
        return model.knownMembers.map(CompassMemberEntity.init)
    }

    func entities(for identifiers: [String]) async throws -> [CompassMemberEntity] {
        await all().filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [CompassMemberEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return await all().filter { $0.name.localizedCaseInsensitiveContains(needle) || needle.localizedCaseInsensitiveContains($0.name) }
    }

    func suggestedEntities() async throws -> [CompassMemberEntity] {
        await all()
    }
}

// MARK: - 어느 쪽 · 몇 km

struct WhereIsMemberIntent: AppIntent {
    static let title: LocalizedStringResource = "어느 쪽에 있나"
    static let description = IntentDescription("그룹 사람이 어느 방향으로 몇 km 떨어져 있는지 알려 줍니다. 위치는 멀리선 약 500 m, 가까우면 약 25 m 로 흐려진 값이에요.")
    /// 사람의 위치라 잠긴 폰에서는 답하지 않는다
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "사람", requestValueDialog: IntentDialog("누구요?"))
    var member: CompassMemberEntity

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$member) 어느 쪽에 있나")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let model = AppModel.shared
        guard model.isInGroup, !model.isDemoMode else { throw CompassIntentError.noGroup }
        guard await model.refreshForSiri() else { throw CompassIntentError.sharingOff }
        guard let them = model.members.first(where: { $0.memberID == member.id }), !them.snapshot.isExpired else {
            throw CompassIntentError.notSharing(member.name)
        }
        guard let me = model.myCoordinate, let meters = them.distance else { throw CompassIntentError.noLocation }

        let km = (meters / 100).rounded() / 10
        let distance = Geo.formattedDistance(meters)
        let name = them.name
        if them.isTooCloseForDirection {
            return .result(value: km, dialog: IntentDialog("\(name)님까지 \(distance), 아주 가까이 있어요. 이만큼 가까우면 방향은 알려 드리지 않아요."))
        }
        let direction = CompassPoint(bearing: Geo.bearing(from: me, to: them.snapshot.coordinate)).name
        if them.snapshot.isStale {
            let ago = them.snapshot.updatedAt.formatted(.relative(presentation: .named))
            return .result(value: km, dialog: IntentDialog("\(name)님까지 \(direction)으로 \(distance)예요. \(ago)에 알린 위치예요."))
        }
        return .result(value: km, dialog: IntentDialog("\(name)님까지 \(direction)으로 \(distance)예요."))
    }
}

/// 방위 여덟 칸. 북쪽에서 시계 방향.
enum CompassPoint: Int, CaseIterable {
    case north, northEast, east, southEast, south, southWest, west, northWest

    init(bearing: Double) {
        self = CompassPoint(rawValue: Int((Geo.normalized(bearing) + 22.5) / 45) % 8) ?? .north
    }

    var name: String {
        switch self {
        case .north: String(localized: "북쪽")
        case .northEast: String(localized: "북동쪽")
        case .east: String(localized: "동쪽")
        case .southEast: String(localized: "남동쪽")
        case .south: String(localized: "남쪽")
        case .southWest: String(localized: "남서쪽")
        case .west: String(localized: "서쪽")
        case .northWest: String(localized: "북서쪽")
        }
    }
}

// MARK: - 마주보자 보내기

struct SendPokeIntent: AppIntent {
    static let title: LocalizedStringResource = "마주보자 보내기"
    static let description = IntentDescription("그룹 사람에게 '마주보자' 알림을 보냅니다. 한 사람에게는 1분에 한 번 보낼 수 있어요.")
    /// 위치를 말하지 않고 부르기만 하니 잠긴 폰에서도 보낸다
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "사람", requestValueDialog: IntentDialog("누구에게 보낼까요?"))
    var member: CompassMemberEntity

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$member)에게 마주보자 보내기")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        guard model.isInGroup, !model.isDemoMode else { throw CompassIntentError.noGroup }
        // 사람이 자리를 옮겼을 수 있으니 지금 자리로 보낸다
        let slot = model.knownMembers.first(where: { $0.memberID == member.id })?.slot ?? member.slot
        let wait = Int(model.pokeCooldownRemaining(slot: slot).rounded(.up))
        if wait > 0 {
            return .result(dialog: IntentDialog("방금 보냈어요. \(wait)초 뒤에 다시 보낼 수 있어요."))
        }
        await model.sendPoke(to: slot)
        if let error = model.pokeError, model.lastPokeSentAt[slot] == nil {
            throw CompassIntentError.pokeFailed(error)
        }
        return .result(dialog: IntentDialog("\(member.name)님에게 마주보자를 보냈어요."))
    }
}

// MARK: - 마주본 날

struct FacedDaysIntent: AppIntent {
    static let title: LocalizedStringResource = "마주본 날"
    static let description = IntentDescription("서로 마주본 날이 며칠인지 알려 줍니다. 이 폰에만 세어 둔 수예요.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let days = AppModel.shared.facedDayCount
        if days == 0 {
            return .result(value: 0, dialog: IntentDialog("아직 서로 마주본 날이 없어요."))
        }
        return .result(value: days, dialog: IntentDialog("서로 마주본 날이 \(days)일이에요."))
    }
}

// MARK: - 나침반 열기

struct OpenCompassIntent: OpenIntent {
    static let title: LocalizedStringResource = "나침반 열기"
    static let description = IntentDescription("나침반을 그 사람에게 맞춰 엽니다.")

    @Parameter(title: "사람")
    var target: CompassMemberEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        let model = AppModel.shared
        let slot = model.knownMembers.first(where: { $0.memberID == target.id })?.slot ?? target.slot
        model.showCompass(slot: slot)
        return .result()
    }
}

enum CompassIntentError: Error, CustomLocalizedStringResourceConvertible {
    case noGroup
    case sharingOff
    case notSharing(String)
    case noLocation
    case pokeFailed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noGroup: "아직 그룹이 없어요. 서로나침반에서 그룹을 만들거나 코드를 넣어 주세요."
        case .sharingOff: "위치 나누기가 꺼져 있어요. 앱에서 켜면 알려 드릴게요."
        case .notSharing(let name): "지금은 \(name)님 위치를 받을 수 없어요. 위치 나누기를 꺼 둔 것 같아요."
        case .noLocation: "내 위치를 아직 몰라요. 위치 권한을 확인해 주세요."
        case .pokeFailed(let reason): "마주보자를 보내지 못했어요. \(reason)"
        }
    }
}

// MARK: - Siri 문구

struct CompassShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WhereIsMemberIntent(),
            phrases: [
                "\(.applicationName)에서 \(\.$member) 어느 쪽이야",
                "\(.applicationName)에서 \(\.$member) 몇 km야",
                "\(.applicationName) \(\.$member) 어디쯤 있어",
                "\(.applicationName)에서 그 사람 어느 쪽이야"
            ],
            shortTitle: "어느 쪽에 있나",
            systemImageName: "location.north.line"
        )
        AppShortcut(
            intent: SendPokeIntent(),
            phrases: [
                "\(.applicationName)에서 \(\.$member)한테 마주보자 보내줘",
                "\(.applicationName)으로 \(\.$member) 마주보자 해줘",
                "\(.applicationName)에서 마주보자 보내줘"
            ],
            shortTitle: "마주보자 보내기",
            systemImageName: "hand.wave"
        )
        AppShortcut(
            intent: FacedDaysIntent(),
            phrases: [
                "\(.applicationName) 우리 며칠 마주봤어",
                "\(.applicationName)에서 마주본 날 알려줘"
            ],
            shortTitle: "마주본 날",
            systemImageName: "calendar"
        )
        AppShortcut(
            intent: OpenCompassIntent(),
            phrases: [
                "\(.applicationName)에서 \(\.$target) 쪽 보여줘",
                "\(.applicationName)으로 \(\.$target) 찾아줘"
            ],
            shortTitle: "나침반 열기",
            systemImageName: "location.north.circle"
        )
    }
}
