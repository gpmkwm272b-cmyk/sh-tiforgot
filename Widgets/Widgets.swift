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
                .containerBackground(for: .widget) { Color(.systemBackground) }
        }.configurationDisplayName(horizon.title)
            .description("Etkin görevlerini bir bakışta gör.")
            .supportedFamilies([.accessoryRectangular, .systemSmall, .systemMedium, .systemLarge])
    }
}

private let wAccent = Color(red: 1.0, green: 0.80, blue: 0.20)

struct ListFace: View {
    @Environment(\.widgetFamily) var family
    let entry: ListEntry
    let horizon: Horizon
    private var limit: Int {
        switch family {
        case .accessoryRectangular: 2
        case .systemSmall: 3
        case .systemLarge: 9
        default: 4
        }
    }
    var body: some View {
        if family == .accessoryRectangular {
            VStack(alignment: .leading, spacing: 1) {
                Text(horizon.title).font(.headline).widgetAccentable()
                if entry.items.isEmpty { Text("Etkin görev yok").font(.caption) }
                ForEach(entry.items.prefix(limit)) { item in
                    Text("• " + item.title).font(.caption).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: horizon == .near ? "bolt.fill" : "calendar")
                        .font(.caption.bold()).foregroundStyle(.black)
                        .frame(width: 22, height: 22).background(wAccent, in: RoundedRectangle(cornerRadius: 6))
                    Text(horizon.title).font(.subheadline.bold()).lineLimit(1)
                    Spacer()
                    if !entry.loadFailed {
                        Text("\(entry.items.count)").font(.caption.bold().monospacedDigit())
                            .padding(.horizontal, 7).padding(.vertical, 2).background(.quaternary, in: Capsule())
                    }
                }
                if entry.loadFailed { Label("Görevler yüklenemedi", systemImage: "arrow.clockwise").font(.caption) }
                else if entry.items.isEmpty {
                    Spacer()
                    Text("Her şey yolunda ✨").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                ForEach(entry.items.prefix(limit)) { item in
                    HStack(spacing: 6) {
                        Image(systemName: "circle").font(.caption.bold()).foregroundStyle(item.important ? wAccent : Color.secondary)
                        Text(item.title).font(.caption.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        if family != .systemSmall {
                            Text(item.allDay == true ? "Gün boyu" : item.eventTime.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

#if canImport(AlarmKit)
import AlarmKit

@available(iOS 26.0, *)
struct WakeCountdown: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<WakeMeta>.self) { _ in
            HStack(spacing: 12) {
                Image(systemName: "alarm.fill").font(.title2).foregroundStyle(wAccent)
                VStack(alignment: .leading) {
                    Text("Alarm ertelendi").font(.headline)
                    Text("10 dakika sonra tekrar çalacak").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding()
        } dynamicIsland: { _ in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { Label("Alarm ertelendi", systemImage: "alarm.fill") }
            } compactLeading: { Image(systemName: "alarm.fill").foregroundStyle(wAccent) }
            compactTrailing: { Image(systemName: "zzz") }
            minimal: { Image(systemName: "alarm.fill").foregroundStyle(wAccent) }
        }
    }
}
#endif

struct LiveCard: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TaskCard.self) { context in
            Group {
                if let rows = context.state.rows, rows.count > 1 {
                    dayList(rows, more: context.state.more ?? 0)
                } else {
                    HStack(spacing: 14) {
                        badge(size: 46)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(context.isStale ? "Süresi doldu" : context.state.title)
                                .font(.headline).foregroundStyle(.white).lineLimit(2)
                            if !context.isStale { when(context.state.start, allDay: context.state.allDay == true).font(.subheadline).foregroundStyle(.white.opacity(0.65)) }
                        }
                        Spacer(minLength: 4)
                        if !context.isStale {
                            Button(intent: CompleteIntent(id: target(context))) {
                                Image(systemName: "checkmark").font(.title3.bold()).foregroundStyle(.black)
                                    .frame(width: 46, height: 46).background(wAccent, in: Circle())
                            }.buttonStyle(.plain).accessibilityLabel("Yapıldı")
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 16)
                }
            }
            .activityBackgroundTint(Color.black.opacity(0.92))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { badge(size: 40).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale {
                        Button(intent: CompleteIntent(id: target(context))) {
                            Image(systemName: "checkmark").font(.headline.bold()).foregroundStyle(.black)
                                .frame(width: 40, height: 40).background(wAccent, in: Circle())
                        }.buttonStyle(.plain).accessibilityLabel("Yapıldı")
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(context.isStale ? "Süresi doldu" : context.state.title).font(.headline).lineLimit(1)
                        if !context.isStale { when(context.state.start, allDay: context.state.allDay == true).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } compactLeading: {
                Image(systemName: "exclamationmark").font(.caption.bold()).foregroundStyle(.black)
                    .frame(width: 20, height: 20).background(wAccent, in: Circle())
            } compactTrailing: {
                Text(context.isStale ? "Bitti" : context.state.title).font(.caption.bold()).lineLimit(1).frame(maxWidth: 70)
            } minimal: {
                Image(systemName: "exclamationmark").font(.caption.bold()).foregroundStyle(.black)
                    .frame(width: 20, height: 20).background(wAccent, in: Circle())
            }
            .keylineTint(wAccent)
        }
    }

    /// The task a Yapıldı button finishes: the first row of the day card, or the card's own task.
    private func target(_ context: ActivityViewContext<TaskCard>) -> UUID {
        context.state.rows?.first?.id ?? context.attributes.id
    }

    /// Every pinned task, each with its own Yapıldı button.
    private func dayList(_ rows: [TaskCard.Row], more: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.prefix(4), id: \.id) { row in
                HStack(spacing: 10) {
                    Button(intent: CompleteIntent(id: row.id)) {
                        Image(systemName: "circle").font(.title3.weight(.semibold)).foregroundStyle(wAccent)
                    }.buttonStyle(.plain).accessibilityLabel("\(row.title), yapıldı")
                    Text(row.title).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 4)
                    if row.allDay {
                        Image(systemName: "sun.max").font(.caption).foregroundStyle(.white.opacity(0.6))
                    } else {
                        Text(row.start, style: .time).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            if rows.count > 4 || more > 0 {
                Text("+\(rows.count - min(rows.count, 4) + more) iş daha · uygulamada").font(.caption2).foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    private func badge(size: CGFloat) -> some View {
        Image(systemName: "exclamationmark").font(.system(size: size * 0.45, weight: .black)).foregroundStyle(.black)
            .frame(width: size, height: size).background(wAccent, in: Circle())
    }

    /// "18.00 · 25 dk" style line: a live countdown before the time, the time itself afterwards.
    @ViewBuilder private func when(_ start: Date, allDay: Bool = false) -> some View {
        if allDay {
            HStack(spacing: 4) { Image(systemName: "sun.max"); Text(start > .now ? "Yarın" : "Bugün") }
        } else if start > .now {
            HStack(spacing: 4) {
                Text(start, style: .time)
                Text("·")
                Text(timerInterval: Date.now...start, countsDown: true).monospacedDigit()
            }
        } else {
            HStack(spacing: 4) { Image(systemName: "clock"); Text(start, style: .time) }
        }
    }
}
/// YGWB: the running set or study block, with one big button.
struct GymLiveCard: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GymCard.self) { context in
            let s = context.state
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text((s.sport ? "🏋️ " : "📚 ") + s.title).font(.headline).foregroundStyle(.white).lineLimit(1)
                    Text(s.detail).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    Text(s.anchor, style: .timer).font(.system(size: 34, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(s.resting ? Color.cyan : wAccent)
                }
                Spacer(minLength: 4)
                Button(intent: GymIntent(s.resting ? "work" : "cooldown")) {
                    Text(s.resting ? "BAŞLA" : "COOL\nDOWN").font(.subheadline.weight(.black)).multilineTextAlignment(.center)
                        .foregroundStyle(.black).frame(width: 84, height: 84)
                        .background(s.resting ? Color.cyan : wAccent, in: Circle())
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .activityBackgroundTint(Color.black.opacity(0.92))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(s.title).font(.headline).lineLimit(1)
                        Text(s.anchor, style: .timer).font(.title2.bold().monospacedDigit()).foregroundStyle(s.resting ? Color.cyan : wAccent)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Button(intent: GymIntent(s.resting ? "work" : "cooldown")) {
                        Text(s.resting ? "BAŞLA" : "COOLDOWN").font(.headline.weight(.black)).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).padding(.vertical, 8).background(s.resting ? Color.cyan : wAccent, in: Capsule())
                    }.buttonStyle(.plain)
                }
            } compactLeading: { Text(s.sport ? "🏋️" : "📚") }
            compactTrailing: { Text(s.anchor, style: .timer).monospacedDigit().frame(maxWidth: 52).foregroundStyle(s.resting ? Color.cyan : wAccent) }
            minimal: { Text(s.sport ? "🏋️" : "📚") }
        }
    }
}

// MARK: - Cycle widget

struct CycleEntry: TimelineEntry {
    let date: Date
    let log: CycleLog?
}

struct CycleProvider: TimelineProvider {
    private func read() -> CycleLog? {
        guard let url = try? Archive.location().deletingLastPathComponent().appendingPathComponent("cycle.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CycleLog.self, from: data)
    }
    func placeholder(in context: Context) -> CycleEntry { CycleEntry(date: .now, log: nil) }
    func getSnapshot(in context: Context, completion: @escaping (CycleEntry) -> Void) { completion(CycleEntry(date: .now, log: read())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CycleEntry>) -> Void) {
        let log = read()
        let cal = TurkeyCalendar.cal
        let today = cal.startOfDay(for: .now)
        // One entry per day so the countdown moves at midnight.
        let entries = (0..<7).map { CycleEntry(date: $0 == 0 ? .now : cal.date(byAdding: .day, value: $0, to: today)!, log: log) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct CycleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "cycle", provider: CycleProvider()) { entry in
            CycleFace(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Döngü")
        .description("Sonraki regle kaç gün kaldığını gösterir.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct CycleFace: View {
    @Environment(\.widgetFamily) var family
    let entry: CycleEntry
    var body: some View {
        let log = entry.log
        let emoji = (log?.forPartner ?? false) ? "🧛" : "🌸"
        let line = text(log)
        switch family {
        case .accessoryInline:
            Text(emoji + " " + line.title)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(emoji + " " + line.title).font(.headline).lineLimit(1)
                if let sub = line.sub { Text(sub).font(.caption).lineLimit(1) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Text(emoji).font(.title)
                Spacer(minLength: 0)
                Text(line.title).font(.headline).minimumScaleFactor(0.7).lineLimit(2)
                if let sub = line.sub { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func text(_ log: CycleLog?) -> (title: String, sub: String?) {
        guard let log, log.enabled else { return ("Döngü takibi kapalı", nil) }
        if log.faceID { return ("Döngü 🔒", "Görmek için uygulamayı aç") }
        guard log.predictsPeriods else { return (log.factor?.title ?? "Tahmin yok", nil) }
        let cal = TurkeyCalendar.cal
        let p = CyclePrediction(log, now: entry.date)
        guard let next = p.nextStarts.first else { return ("İlk regl tarihini gir", nil) }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: entry.date), to: next).day ?? 0
        let title = days <= 0 ? "Regl bugün bekleniyor" : "Regl ~\(days) gün sonra"
        return (title, p.cycleDay(entry.date).map { "Döngünün \($0). günü" })
    }
}

@main
struct ForgotWidgets: WidgetBundle {
    var body: some Widget {
        ListWidget(horizon: .near)
        ListWidget(horizon: .later)
        LiveCard()
        GymLiveCard()
        CycleWidget()
        if #available(iOS 18.0, *) {
            AddTaskControl()
            WakeControl()
            ListsControl()
        }
        if #available(iOS 26.0, *) { WakeCountdown() }
    }
}

@available(iOS 18.0, *)
struct AddTaskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "control.addTask") {
            ControlWidgetButton(action: OpenAddTaskIntent()) { Label("Görev ekle", systemImage: "plus.circle.fill") }
        }.displayName("Görev ekle").description("Sh.t I Forgot’ta hızlıca görev yaz.")
    }
}

@available(iOS 18.0, *)
struct WakeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "control.wake") {
            ControlWidgetButton(action: OpenWakeIntent()) { Label("Beni uyandır", systemImage: "alarm.fill") }
        }.displayName("Beni uyandır").description("Alarm kurma ekranını açar.")
    }
}

@available(iOS 18.0, *)
struct ListsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "control.lists") {
            ControlWidgetButton(action: OpenListsIntent()) { Label("Listelerim", systemImage: "list.bullet.rectangle.fill") }
        }.displayName("Listelerim").description("Market gibi listelerini açar.")
    }
}
