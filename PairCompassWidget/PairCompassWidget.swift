import CloudKit
import SwiftUI
import WidgetKit

/// "나를 바라본 순간" — who last turned towards me, on the home and lock screen.
///
/// The widget fetches the group itself (the app is usually closed exactly when
/// somebody looks my way) and adds what it sees to the shared look history.
/// It is a Pro feature; without Pro it shows what it would do and opens the paywall.
@main
struct PairCompassWidgetBundle: WidgetBundle {
    var body: some Widget {
        LooksWidget()
        CallsWidget()
    }
}

struct LooksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LooksWidget", provider: LooksProvider()) { entry in
            LooksWidgetView(entry: entry)
                .containerBackground(for: .widget) { LooksPalette.background }
                .widgetURL(entry.isPro ? WidgetLink.looks.url : WidgetLink.pro.url)
        }
        .configurationDisplayName("나를 바라본 순간")
        .description("그 사람이 언제 내 쪽을 바라봤는지 보여 줘요.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct LooksEntry: TimelineEntry {
    var date: Date
    var summary: LooksSummary
    var isPro: Bool
}

struct LooksProvider: TimelineProvider {

    func placeholder(in context: Context) -> LooksEntry {
        LooksEntry(date: Date(), summary: .sample(), isPro: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (LooksEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(currentEntry())
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LooksEntry>) -> Void) {
        Task {
            await refreshHistory()
            // WidgetKit rations refreshes; a quarter of an hour is what it tends to allow.
            let next = Date().addingTimeInterval(15 * 60)
            completion(Timeline(entries: [currentEntry()], policy: .after(next)))
        }
    }

    private func currentEntry() -> LooksEntry {
        LooksEntry(date: Date(),
                   summary: LooksSummary(history: SharedStore.looks,
                                         facedDayCount: SharedStore.facedDayCount,
                                         inGroup: !SharedStore.groupCode.isEmpty),
                   isPro: SharedStore.isPro())
    }

    /// One fetch of the group on screen, the same four record reads the app does.
    /// Only with Pro and sharing on — off means nothing is fetched, like the app.
    private func refreshHistory() async {
        let code = SharedStore.groupCode
        let me = SharedStore.memberID
        guard SharedStore.isPro(), SharedStore.isSharing, !code.isEmpty, !me.isEmpty else { return }
        let database = CKContainer(identifier: SharedStore.cloudContainer).publicCloudDatabase
        guard let snapshots = try? await BeaconSnapshot.fetchGroup(code: code, from: database) else { return }
        var history = SharedStore.looks
        if history.note(snapshots, me: me) { SharedStore.looks = history }
    }
}

struct LooksWidgetView: View {
    let entry: LooksEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.isPro {
            content
        } else {
            locked
        }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemMedium:
            LooksMediumCard(summary: entry.summary)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("나를 바라본 순간", systemImage: "eye.fill")
                    .font(.caption2.weight(.semibold))
                if let look = entry.summary.latest {
                    Text(look.name.isEmpty ? String(localized: "친구") : look.name)
                        .font(.headline)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    Text(look.end, style: .relative)
                        .font(.caption)
                } else {
                    Text("아직 없어요").font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            if let look = entry.summary.latest {
                Label {
                    Text("\(look.name) · \(look.end, style: .relative)")
                } icon: {
                    Image(systemName: "eye.fill")
                }
            } else {
                Label("나를 바라본 순간", systemImage: "eye.fill")
            }
        default:
            LooksSmallCard(summary: entry.summary)
        }
    }

    /// What it would show, dimmed, and one line about Pro. Tapping opens the paywall.
    @ViewBuilder
    private var locked: some View {
        switch family {
        case .accessoryRectangular, .accessoryInline:
            Label("서로나침반 Pro", systemImage: "lock.fill")
        default:
            VStack(alignment: .leading, spacing: 8) {
                Label("나를 바라본 순간", systemImage: "eye.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("그 사람이 나를 바라보면 여기에 보여요")
                    .font(.footnote.weight(.medium))
                Label("Pro로 열기", systemImage: "lock.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.orange)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 나를 부른 기록

/// Who called me and when: 마주보자 or 보고 있어요. The widget reads the call
/// records itself, so the list fills up even with notifications turned off.
/// A Pro feature, like the looks widget.
struct CallsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CallsWidget", provider: CallsProvider()) { entry in
            CallsWidgetView(entry: entry)
                .containerBackground(for: .widget) { LooksPalette.background }
                .widgetURL(entry.isPro ? nil : WidgetLink.pro.url)
        }
        .configurationDisplayName("나를 부른 기록")
        .description("알림을 꺼 두어도 누가 언제 나를 불렀는지 보여 줘요.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct CallsEntry: TimelineEntry {
    var date: Date
    var calls: CallHistory
    var inGroup: Bool
    var isPro: Bool
}

struct CallsProvider: TimelineProvider {

    func placeholder(in context: Context) -> CallsEntry {
        CallsEntry(date: Date(), calls: .sample(), inGroup: true, isPro: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (CallsEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CallsEntry>) -> Void) {
        Task {
            await refreshCalls()
            let next = Date().addingTimeInterval(15 * 60)
            completion(Timeline(entries: [currentEntry()], policy: .after(next)))
        }
    }

    private func currentEntry() -> CallsEntry {
        CallsEntry(date: Date(), calls: SharedStore.calls,
                   inGroup: !SharedStore.groupCode.isEmpty, isPro: SharedStore.isPro())
    }

    /// Finds my seat in the group on screen, then reads the calls addressed to it.
    private func refreshCalls() async {
        let code = SharedStore.groupCode
        let me = SharedStore.memberID
        guard SharedStore.isPro(), !code.isEmpty, !me.isEmpty else { return }
        let database = CKContainer(identifier: SharedStore.cloudContainer).publicCloudDatabase
        guard let group = try? await BeaconSnapshot.fetchGroup(code: code, from: database),
              let mySlot = group.first(where: { $0.memberID == me })?.slot,
              let calls = try? await CallHistory.fetch(code: code, toSlot: mySlot, from: database)
        else { return }
        var history = SharedStore.calls
        if history.note(calls) { SharedStore.calls = history }
    }
}

extension CallHistory {
    /// For the widget gallery.
    static func sample(now: Date = Date()) -> CallHistory {
        var history = CallHistory()
        let name = String(localized: "지수")
        history.note([
            Call(kind: .invite, fromSlot: 4, name: name, at: now.addingTimeInterval(-12 * 60)),
            Call(kind: .glance, fromSlot: 4, name: name, at: now.addingTimeInterval(-3 * 3600)),
            Call(kind: .invite, fromSlot: 2, name: String(localized: "민준"), at: now.addingTimeInterval(-6 * 3600)),
        ], now: now)
        return history
    }
}

extension CallHistory.Call {
    var displayName: String { name.isEmpty ? String(localized: "친구") : name }
    var symbol: String { kind == .invite ? "bell.fill" : "eye.fill" }
    /// What they did, as the rest of a sentence after their name.
    var action: LocalizedStringKey { kind == .invite ? "마주보자고 했어요" : "보고 있다고 알렸어요" }
    var shortAction: LocalizedStringKey { kind == .invite ? "마주보자" : "보고 있어요" }
}

struct CallsWidgetView: View {
    let entry: CallsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.isPro {
            content
        } else {
            locked
        }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemMedium:
            HStack(alignment: .top, spacing: 14) {
                small
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(entry.calls.calls.prefix(3)) { call in
                        HStack(spacing: 6) {
                            Image(systemName: call.symbol)
                                .font(.caption2)
                                .foregroundStyle(GroupSlot.color(for: call.fromSlot))
                            Text(call.displayName)
                                .font(.caption.weight(.semibold))
                                .lineLimit(2).minimumScaleFactor(0.7)
                            Spacer(minLength: 4)
                            Text(call.at, format: .dateTime.hour().minute())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("나를 부른 기록", systemImage: "bell.fill")
                    .font(.caption2.weight(.semibold))
                if let call = entry.calls.latest {
                    Text(call.displayName)
                        .font(.headline)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    HStack(spacing: 4) {
                        Text(call.shortAction)
                        Text(call.at, style: .relative)
                    }
                    .font(.caption)
                } else {
                    Text("아직 없어요").font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            if let call = entry.calls.latest {
                Label {
                    Text("\(call.displayName) · \(call.at, style: .relative)")
                } icon: {
                    Image(systemName: call.symbol)
                }
            } else {
                Label("나를 부른 기록", systemImage: "bell.fill")
            }
        default:
            small
        }
    }

    /// The latest call large: who, what, how long ago, and today's count.
    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("나를 부른 기록", systemImage: "bell.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let call = entry.calls.latest {
                Text(call.displayName)
                    .font(.headline)
                    .foregroundStyle(GroupSlot.color(for: call.fromSlot))
                    .lineLimit(2).minimumScaleFactor(0.7)
                Text(call.at, style: .relative)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .lineLimit(2).minimumScaleFactor(0.6)
                Text(call.action)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(entry.inGroup ? "아직 부른 사람이 없어요" : "그룹에 들어가면 여기에 보여요")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            let today = entry.calls.today().count
            if today > 0 {
                Label("오늘 \(today)번", systemImage: "bell.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var locked: some View {
        switch family {
        case .accessoryRectangular, .accessoryInline:
            Label("서로나침반 Pro", systemImage: "lock.fill")
        default:
            VStack(alignment: .leading, spacing: 8) {
                Label("나를 부른 기록", systemImage: "bell.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("알림을 꺼 두어도 누가 불렀는지 여기에 보여요")
                    .font(.footnote.weight(.medium))
                Label("Pro로 열기", systemImage: "lock.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.orange)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}
