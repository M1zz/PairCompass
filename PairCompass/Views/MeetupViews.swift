import LeeoKit
import SwiftUI

extension Meetup {
    /// "12월 27일 (일) 오후 9:00", in the reader's own time zone.
    var when: String {
        meetAt.formatted(.dateTime.month().day().weekday().hour().minute())
    }
}

extension MeetupBook.Pair {
    var name: String { partner.name.isEmpty ? String(localized: "친구") : partner.name }
    var color: Color { GroupSlot.color(for: partner.slot) }
}

/// One promise with one person: make it, answer it, wait for it.
struct MeetupSheet: View {
    let pair: MeetupBook.Pair

    @Environment(AppModel.self) private var model
    @EnvironmentObject private var pro: LeeoStore
    @Environment(\.dismiss) private var dismiss
    @State private var date = Meetup.suggested()
    @State private var paywall: ProFeature?
    @State private var now = Date()

    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private var meetup: Meetup? { model.meetups.current(with: pair.partner.memberID, in: pair.groupCode, at: now) }

    var body: some View {
        NavigationStack {
            Form {
                if let meetup { existing(meetup) } else { new }
                if let error = model.meetups.error {
                    Text(error).foregroundStyle(.orange)
                }
            }
            .disabled(model.meetups.isSending)
            .navigationTitle("\(pair.name)님과 만나기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
        }
        .onReceive(clock) { now = $0 }
        .task { await model.meetups.refresh() }
        .proPaywall($paywall, store: pro)
        .presentationDetents([.medium, .large])
    }

    // MARK: Making one

    @ViewBuilder private var new: some View {
        Section {
            DatePicker("날짜와 시간", selection: $date, in: Meetup.earliest(after: now)...Meetup.latest(after: now))
        } footer: {
            Text("내일부터 고를 수 있어요. \(pair.name)님이 좋다고 하면 약속이 체결돼요.").font(.body)
        }
        Section {
            Button {
                guard pro.hasPro else { return paywall = .meetup }
                Task {
                    await model.meetups.propose(to: pair, at: date)
                    await model.allowMeetupAlarms()
                }
            } label: {
                LabeledContent {
                    if !pro.hasPro { ProBadge() }
                } label: {
                    Label {
                        Text("약속 보내기")
                    } icon: {
                        LeeoPhaseIcon(model.meetups.isSending ? .loading : .idle, idle: "paperplane.fill")
                    }
                }
            }
            .leeoShake(trigger: model.meetups.error, when: model.meetups.error != nil)
        }
    }

    // MARK: One that is there

    @ViewBuilder private func existing(_ meetup: Meetup) -> some View {
        let asked = meetup.awaitsAnswer(from: model.memberID)
        Section {
            VStack(alignment: .leading, spacing: 6) {
                MeetupStateLabel(meetup: meetup)
                Text(verbatim: meetup.when).font(.title2.weight(.bold))
                Group {
                    if model.meetups.isKept(meetup) {
                        Text("약속대로 만났어요")
                    } else if asked {
                        Text("\(pair.name)님이 만나자고 해요")
                    } else if meetup.state == .pending {
                        Text("\(pair.name)님의 답을 기다리고 있어요. 아직 못 봤을 수도 있어요.")
                    } else {
                        Text("10분 전과 정각에 알려 드려요. 그때 앱을 열고 서로 마주봐요.")
                    }
                }
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
        Section {
            if asked {
                Button {
                    Task {
                        await model.meetups.accept(meetup)
                        await model.allowMeetupAlarms()
                    }
                } label: { Label("좋아요", systemImage: "checkmark.circle.fill") }
                .leeoShake(trigger: model.meetups.error, when: model.meetups.error != nil)
                Button(role: .destructive) { callOff(meetup) } label: { Label("어려워요", systemImage: "xmark.circle") }
            } else {
                if meetup.state == .pending {
                    let isResting = now.timeIntervalSince(meetup.changedAt) < Meetup.remindAfter
                    Button { Task { await model.meetups.remind(meetup) } } label: {
                        Label(isResting ? "알렸어요" : "다시 알리기", systemImage: isResting ? "checkmark" : "bell.fill")
                    }
                    .disabled(isResting)
                }
                Button(role: .destructive) { callOff(meetup) } label: { Label("약속 취소", systemImage: "xmark.circle") }
            }
        }
    }

    private func callOff(_ meetup: Meetup) {
        Task { if await model.meetups.callOff(meetup) { dismiss() } }
    }
}

/// 체결 or 미체결, in one word.
struct MeetupStateLabel: View {
    let meetup: Meetup

    var body: some View {
        let isAgreed = meetup.state == .agreed
        Label(isAgreed ? "체결" : "미체결", systemImage: isAgreed ? "checkmark.seal.fill" : "hourglass")
            .fontWeight(.semibold)
            .foregroundStyle(isAgreed ? Color.green : Color.orange)
    }
}

/// 그룹 탭: a row per person in the group on screen.
struct MeetupSection: View {
    @Environment(AppModel.self) private var model
    @Binding var opened: MeetupBook.Pair?

    var body: some View {
        let pairs = model.meetupPairsHere
        if !pairs.isEmpty {
            Section {
                ForEach(pairs) { pair in
                    Button { opened = pair } label: { row(pair) }.tint(.primary)
                }
            } header: {
                Text("만나기 약속")
            } footer: {
                Text("시간을 정해 두고, 그때 함께 앱을 열어 마주봐요.")
            }
        }
    }

    private func row(_ pair: MeetupBook.Pair) -> some View {
        HStack(spacing: 10) {
            Circle().fill(pair.color).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: pair.name)
                if let meetup = model.meetups.current(with: pair.partner.memberID, in: pair.groupCode) {
                    Text(verbatim: meetup.when).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let meetup = model.meetups.current(with: pair.partner.memberID, in: pair.groupCode) {
                MeetupStateLabel(meetup: meetup)
            } else {
                Text("약속 잡기").foregroundStyle(.orange)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
