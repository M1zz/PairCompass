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
