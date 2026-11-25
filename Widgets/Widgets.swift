import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

struct ListEntry: TimelineEntry {
    let date: Date
    let items: [Reminder]
    var loadFailed = false
}

struct Provider: TimelineProvider {
    let horizon: Horizon
    func placeholder(in context: Context) -> ListEntry { ListEntry(date: .now, items: []) }
    func getSnapshot(in context: Context, completion: @escaping (ListEntry) -> Void) {
        let now = Date()
        do { completion(ListEntry(date: now, items: Archive.visible(try Archive.read(), horizon, at: now))) }
        catch { completion(ListEntry(date: now, items: [], loadFailed: true)) }
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ListEntry>) -> Void) {
        let now = Date()
        let all: [Reminder]
        do { all = try Archive.read().filter { !$0.done && $0.horizon == horizon } }
        catch {
            completion(Timeline(entries: [ListEntry(date: now, items: [], loadFailed: true)], policy: .after(now.addingTimeInterval(300))))
            return
        }
        let changes = Set(all.flatMap { [$0.start, $0.end].compactMap { $0 } }.filter { $0 > now }).sorted()
        let dates = [now] + Array(changes.prefix(40))
        let entries = dates.map { ListEntry(date: $0, items: Archive.visible(all, horizon, at: $0)) }
        completion(Timeline(entries: entries, policy: changes.count > 40 ? .atEnd : .never))
    }
}

struct ListWidget: Widget {
    var horizon: Horizon = .near
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "list." + horizon.rawValue, provider: Provider(horizon: horizon)) { entry in
            ListFace(entry: entry, horizon: horizon)
                .containerBackground(.fill.tertiary, for: .widget)
        }.configurationDisplayName(horizon.title)
            .description("Etkin görevlerini bir bakışta gör.")
            .supportedFamilies([.accessoryRectangular, .systemMedium])
    }
}

struct ListFace: View {
    @Environment(\.widgetFamily) var family
    let entry: ListEntry
    let horizon: Horizon
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(horizon.title).font(.headline)
                Spacer()
                if !entry.loadFailed { Text("\(entry.items.count)").font(.caption.monospacedDigit()) }
            }
            if entry.loadFailed { Label("Görevler yüklenemedi", systemImage: "arrow.clockwise").font(.caption) }
            else if entry.items.isEmpty { Text("Etkin görev yok").font(.caption) }
            ForEach(entry.items.prefix(family == .accessoryRectangular ? 2 : 4)) { item in
                Label(item.title, systemImage: item.important ? "bell.fill" : "circle").font(.caption).lineLimit(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LiveCard: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TaskCard.self) { context in
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("sh.tiforgot · Yakın zamanda").font(.caption.bold())
                    if !context.isStale { Text(context.state.start, style: .time).font(.headline.monospacedDigit()) }
                    Text(context.isStale ? "Görevin süresi doldu" : context.state.title).font(.headline)
                }
                Spacer()
                if !context.isStale {
                    Button(intent: CompleteIntent(id: context.attributes.id)) { Label("Yapıldı", systemImage: "checkmark") }
                }
            }.padding().activityBackgroundTint(.indigo.opacity(0.18))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text("sh.tiforgot").font(.caption.bold()) }
                DynamicIslandExpandedRegion(.center) {
                    VStack { Text(context.isStale ? "Süresi doldu" : context.state.title)
                        if !context.isStale { Text(context.state.start, style: .time) }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !context.isStale {
                        Button(intent: CompleteIntent(id: context.attributes.id)) { Label("Yapıldı", systemImage: "checkmark") }
                    }
                }
            } compactLeading: { Image(systemName: "checklist") }
            compactTrailing: { Text(context.isStale ? "Bitti" : context.state.title).lineLimit(1) }
            minimal: { Image(systemName: "checklist") }
        }
    }
}

@main
struct ForgotWidgets: WidgetBundle {
    var body: some Widget {
        ListWidget(horizon: .near)
        ListWidget(horizon: .later)
        LiveCard()
    }
}
