import LeeoKit
import SwiftUI

/// Asked once, before any position is read or sent: the location terms, handing
/// the blurred position to my groups, and being fourteen or older.
struct LocationConsentScreen: View {
    @Environment(AppModel.self) private var model
    @State private var terms = false
    @State private var providing = false
    @State private var age = false
    @State private var showsTerms = false

    private var all: Bool { terms && providing && age }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Image(systemName: "location.north.circle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("서로의 방향을 보려면\n위치가 필요해요")
                            .font(.title.weight(.bold))
                        Text("정확한 위치는 보내지 않아요. 평소엔 약 500m, 그룹 사람이 2km 안에 있을 때만 약 25m 단위로 흐려서 보내요.")
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        ConsentRow(isOn: Binding(get: { all }, set: { terms = $0; providing = $0; age = $0 }),
                                   title: "모두 동의해요")
                            .fontWeight(.semibold)
                        Divider()
                        ConsentRow(isOn: $terms, title: "위치기반서비스 이용약관에 동의해요")
                        Button("약관 보기") { showsTerms = true }
                            .padding(.leading, 40)
                            .padding(.bottom, 12)
                        ConsentRow(isOn: $providing, title: "같은 그룹 사람에게 내 위치를 제공해요",
                                   detail: "서로의 방향과 거리를 보여 주려고 제공해요. 누구에게 언제 제공했는지는 30일마다 모아서 알려 드려요.")
                        ConsentRow(isOn: $age, title: "만 14세 이상이에요")
                    }
                    .padding(.horizontal, 16)
                    .background(RoundedRectangle(cornerRadius: 20).fill(.white.opacity(0.07)))
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            // 피사계 심도: 약관을 읽는 동안 동의 화면이 뒤로 물러난다 (→ LeeoCamera)
            .leeoDepth(showsTerms)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 12) {
                    Button { model.agreeToLocationTerms() } label: {
                        Text("시작하기").fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!all)
                    Button("나중에 할게요") { model.postponeLocationTerms() }
                        .foregroundStyle(.secondary)
                }
                .controlSize(.large)
                .frame(maxWidth: 520)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(.black)
            }
            .sheet(isPresented: $showsTerms) {
                NavigationStack {
                    LocationTermsScreen()
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { showsTerms = false } } }
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

private struct ConsentRow: View {
    @Binding var isOn: Bool
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Color.orange : Color.secondary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    if let detail { Text(detail).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// 위치기반서비스 이용약관, inside the app so it can be read offline.
struct LocationTermsScreen: View {
    var body: some View {
        List {
            ForEach(Self.articles) { article in
                Section(article.title) { Text(article.body) }
            }
        }
        .navigationTitle("위치기반서비스 이용약관")
        .navigationBarTitleDisplayMode(.inline)
    }

    struct Article: Identifiable {
        let title: String
        let body: String
        var id: String { title }
    }

    static var articles: [Article] {
        let contact = [
            String(localized: "상호: \(OperatorInfo.name)"),
            String(localized: "주소: \(OperatorInfo.address)"),
            String(localized: "전화: \(OperatorInfo.phone)"),
            String(localized: "이메일: \(OperatorInfo.email)"),
            String(localized: "위치정보관리책임자: 대표자가 맡고 있어요. 위 연락처로 문의해 주세요."),
        ]
        return [
            .init(title: String(localized: "1. 사업자"), body: contact.joined(separator: "\n")),
            .init(title: String(localized: "2. 서비스 내용"),
                  body: String(localized: "같은 그룹에 있는 사람이 어느 쪽에, 얼마나 멀리 있는지 보여 주고 서로 마주보게 도와요. 기본 기능은 무료이고, 더 쓰고 싶은 기능은 Pro로 살 수 있어요.")),
            .init(title: String(localized: "3. 위치를 얻고 쓰는 방법"),
                  body: String(localized: "앱을 쓰는 동안에만 아이폰의 위치 기능으로 위치를 얻어요. 폰을 떠나기 전에 약 500m 단위로, 그룹 사람이 2km 안에 있을 때만 약 25m 단위로 흐려요. 앱을 닫으면 위치를 얻지 않아요.")),
            .init(title: String(localized: "4. 위치를 받는 사람과 목적"),
                  body: String(localized: "내가 들어가 있는 그룹의 사람에게, 서로의 방향과 거리를 보여 주려고 제공해요. 그 밖의 누구에게도 제공하지 않고 광고나 분석에 쓰지 않아요.")),
            .init(title: String(localized: "5. 제공 내역 알림"),
                  body: String(localized: "받은 사람, 제공한 때, 목적을 30일마다 모아서 이 폰으로 알려 드려요. 그 전에도 그룹 탭의 내 위치 제공 내역에서 언제든 볼 수 있어요.")),
            .init(title: String(localized: "6. 보관하는 기간"),
                  body: String(localized: "마지막으로 보낸 흐린 위치 하나만 두고, 새로 보내면 덮어써요. 방향 나누기를 끄거나 그룹을 나가면 바로 지워요. 앱을 오래 열지 않으면 7일이 지난 뒤부터 아무에게도 보이지 않고, 그 뒤 그룹 사람이 앱을 열 때 지워져요. 지나온 길은 저장하지 않아요.")),
            .init(title: String(localized: "7. 제공 기록의 보관"),
                  body: String(localized: "위치정보법 제16조 제2항에 따라 누구에게 언제 제공했는지를 자동으로 기록하고 6개월 동안 보관해요. 이 기록에 위치는 들어가지 않아요.")),
            .init(title: String(localized: "8. 내 권리"),
                  body: String(localized: "방향 나누기를 꺼서 언제든 잠시 멈출 수 있어요. 그룹 탭의 위치 동의 철회로 동의를 거둘 수 있고, 그러면 내 위치와 제공 기록을 바로 지워요. 기록을 보여 달라거나 잘못된 것을 고쳐 달라고 요청할 수도 있어요.")),
            .init(title: String(localized: "9. 만 14세 미만"),
                  body: String(localized: "만 14세 미만은 이 서비스를 쓸 수 없어요. 만 14세 미만의 위치를 받은 것을 알게 되면 바로 지워요. 법정대리인도 지워 달라고 요청할 수 있어요.")),
            .init(title: String(localized: "10. 손해배상과 분쟁"),
                  body: String(localized: "사업자가 위치정보법을 어겨 손해가 생기면 배상을 요구할 수 있어요. 다툼이 풀리지 않으면 방송미디어통신위원회에 재정을 신청하거나 개인정보분쟁조정위원회에 조정을 신청할 수 있어요.")),
            .init(title: String(localized: "11. 시행일"),
                  body: String(localized: "이 약관은 2026년 12월 26일부터 시행해요. 바뀌면 앱에서 먼저 알리고, 중요한 내용이면 다시 동의를 받아요.")),
        ]
    }
}

/// 내 위치 제공 내역: who received my position, day by day. No positions in it.
struct ProvisionLogScreen: View {
    @Environment(AppModel.self) private var model

    private var entries: [ProvisionEntry] {
        model.ledger.log.entries.filter { !$0.recipients.isEmpty }.sorted { $0.lastAt > $1.lastAt }
    }

    var body: some View {
        List {
            Section {
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.firstAt, format: .dateTime.year().month().day().weekday())
                            .fontWeight(.semibold)
                        Text("받은 사람: \(names(entry))")
                        Text("\(entry.firstAt.formatted(date: .omitted, time: .shortened))부터 \(entry.lastAt.formatted(date: .omitted, time: .shortened))까지 \(entry.count)번")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                Text("서로의 방향과 거리를 보여 주려고 제공했어요. 위치 자체는 기록하지 않고, 내역은 6개월 뒤에 지워요.")
                    .font(.body)
            }
        }
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView("아직 제공한 내역이 없어요", systemImage: "location.slash")
            }
        }
        .navigationTitle("내 위치 제공 내역")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func names(_ entry: ProvisionEntry) -> String {
        entry.recipients.map { $0.name.isEmpty ? String(localized: "친구") : $0.name }
            .formatted(.list(type: .and))
    }
}
