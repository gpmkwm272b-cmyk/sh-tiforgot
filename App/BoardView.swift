import SwiftUI
import UserNotifications

#if canImport(AlarmKit)
import AlarmKit
#endif

// Matches the app icon: black, white and a warm yellow.
let accent = Color(red: 1.0, green: 0.80, blue: 0.20)

final class AlertsDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AlertAction.register()
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await Board.shared.handle(response)
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

@main
struct ForgotApp: App {
    @UIApplicationDelegateAdaptor(AlertsDelegate.self) var delegate
    @StateObject private var board = Board.shared
    @Environment(\.scenePhase) var phase

    var body: some Scene {
        WindowGroup {
            TabView(selection: $board.tab) {
                BoardView().tabItem { Label("Doğrudan giriş", systemImage: "square.and.pencil") }.tag(0)
                CalendarScreen().tabItem { Label("Takvim", systemImage: "calendar") }.tag(1)
            }.environmentObject(board)
                .environment(\.calendar, TurkeyCalendar.cal)
                .environment(\.timeZone, TurkeyCalendar.cal.timeZone)
                .environment(\.locale, Locale(identifier: "tr_TR"))
                .onAppear { board.load() }
                .onChange(of: phase) { _, value in
                    if value == .active { board.load() }
                }
        }
    }
}

struct BoardView: View {
    @EnvironmentObject var board: Board
    @State private var edit: Reminder?
    @State private var showArchive = false
    @State private var tick = Date.now
    @State private var invitation: Invitation?
    @State private var newAnnual: AnnualDay?
    @State private var quickTitle = ""
    @FocusState private var quickFocused: Bool
    @State private var showWake = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tick, format: .dateTime.weekday(.wide).day().month(.wide))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        Image("Logo").resizable().scaledToFit().frame(maxWidth: 300).accessibilityLabel("Shit I Forgot")
                    }
                    quickEntry
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        tile("Beni uyandır", "alarm.fill") { showWake = true }
                        tile("Toplantı", "video.fill") {
                            let (draft, _) = MeetingForm.draft("")
                            invitation = nil
                            edit = draft
                        }
                        tile("Yıllık gün", "gift.fill") { newAnnual = AnnualDay() }
                        PasteButton(payloadType: String.self) { strings in
                            let (item, parsed) = MeetingForm.draft(strings.joined(separator: "\n"))
                            invitation = parsed
                            edit = item
                        }.labelStyle(.titleAndIcon).buttonBorderShape(.roundedRectangle(radius: 18))
                            .tint(.primary).frame(maxWidth: .infinity, minHeight: 64)
                    }
                    if let note = board.notificationNote {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "bell.badge.fill").foregroundStyle(accent).font(.title3)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(note).font(.footnote)
                                Button("Bildirim ayarları") { Task { await enableAlerts() } }.font(.footnote.bold())
                            }
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 18))
                    }
                    ForEach(Horizon.allCases, id: \.self) { horizon in
                        section(horizon.title, Archive.visible(board.items, horizon, at: tick),
                                empty: horizon == .near ? "Şu an yakın bir işin yok." : "Uzun vadeli listen boş.")
                    }
                    let scheduled = board.items.filter { !$0.done && $0.start > tick }.sorted { $0.start < $1.start }
                    if !scheduled.isEmpty { section("Planlananlar", scheduled, empty: "") }
                    let history = board.items.filter { $0.done || ($0.end ?? .distantFuture) <= tick }
                    if !history.isEmpty {
                        DisclosureGroup("Geçmiş (\(history.count))", isExpanded: $showArchive) {
                            ForEach(history) { item in
                                HStack {
                                    Image(systemName: item.done ? "checkmark.circle.fill" : "clock")
                                        .foregroundStyle(item.done ? accent : .secondary)
                                    Text(item.title).strikethrough(item.done).foregroundStyle(.secondary)
                                    Spacer()
                                    if item.canUndo(at: tick) {
                                        Button("Geri al") { undo(item.id) }.font(.footnote.bold())
                                    } else { Text(item.done ? "Yapıldı" : "Süresi doldu").font(.caption).foregroundStyle(.secondary) }
                                }.padding(.vertical, 6)
                            }
                        }.font(.headline).padding(16)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                if let recent = board.items.filter({ $0.canUndo(at: tick) }).max(by: { ($0.undoUntil ?? .distantPast) < ($1.undoUntil ?? .distantPast) }) {
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                        Text(recent.title + " · Yapıldı").lineLimit(1)
                        Spacer()
                        Button("Geri al") { undo(recent.id) }.fontWeight(.bold).foregroundStyle(accent)
                    }.padding(14).foregroundStyle(.white)
                        .background(Color.black.opacity(0.88), in: Capsule())
                        .padding(.horizontal, 16).padding(.bottom, 8)
                }
            }
            .sheet(isPresented: $showWake) { WakeSheet() }
            .sheet(item: $newAnnual) { AnnualEditor(day: $0) }
            .sheet(item: $edit) { item in
                if item.meeting == true {
                    MeetingForm(item: item, confirmed: invitation.map { $0.dates.count == 1 } ?? true, invitation: invitation, finish: { edit = nil; board.load() }, cancel: { edit = nil })
                } else { Editor(item: item) }
            }
            .onChange(of: board.openedItem, initial: true) { _, opened in
                guard let opened else { return }
                invitation = nil
                edit = opened
                board.openedItem = nil
            }
            .alert("sh.tiforgot", isPresented: Binding(get: { board.tab == 0 && board.message != nil }, set: { if !$0 { board.message = nil } })) {
                Button("Tamam") { board.message = nil }
            } message: { Text(board.message ?? "") }
            .task(id: board.items) {
                while !Task.isCancelled {
                    tick = .now
                    let next = board.items.flatMap { [$0.start, $0.end, $0.undoUntil].compactMap { $0 } }.filter { $0 > tick }.min()
                    let delay = min(3600, max(0.1, next?.timeIntervalSince(tick) ?? 3600))
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    board.load()
                }
            }
        }.tint(accent)
    }

    var quickEntry: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil").foregroundStyle(.secondary)
            TextField("Neyi hatırlamak istiyorsun?", text: $quickTitle)
                .focused($quickFocused).submitLabel(.next)
                .onSubmit(openQuick)
                .accessibilityLabel("Görev adı")
            Button(action: openQuick) {
                Image(systemName: "plus").font(.headline.bold()).foregroundStyle(.black)
                    .frame(width: 38, height: 38).background(accent, in: Circle())
            }.accessibilityLabel("Görev ekle")
        }.padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
            .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }

    // Opens the full editor so the time can be chosen, prefilled with what was typed.
    func openQuick() {
        var item = Reminder()
        item.title = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        item.start = .now.addingTimeInterval(3600)
        quickTitle = ""; quickFocused = false
        invitation = nil
        edit = item
    }

    func tile(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.headline).foregroundStyle(.black)
                    .frame(width: 34, height: 34).background(accent, in: RoundedRectangle(cornerRadius: 10))
                Text(title).font(.subheadline.bold()).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }.padding(12).frame(maxWidth: .infinity, minHeight: 64)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        }.buttonStyle(.plain)
    }

    func undo(_ id: UUID) {
        do { try board.undo(id) } catch { board.message = error.localizedDescription }
    }

    func section(_ title: String, _ items: [Reminder], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.bold())
                Spacer()
                Text("\(items.count)").font(.caption.bold().monospacedDigit())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color(.tertiarySystemFill), in: Capsule())
            }
            if items.isEmpty {
                Text(empty).font(.subheadline).foregroundStyle(.secondary)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Button {
                            do { try board.complete(item.id) } catch { board.message = error.localizedDescription }
                        } label: {
                            Image(systemName: "circle").font(.title2.weight(.semibold))
                                .foregroundStyle(item.important ? accent : Color.secondary)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("\(item.title), yapıldı olarak işaretle")
                        Button { invitation = nil; edit = item } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.headline).foregroundStyle(.primary)
                                HStack(spacing: 8) {
                                    Label { Text(item.eventTime, format: .dateTime.day().month().hour().minute()) }
                                        icon: { Image(systemName: item.meeting == true ? "video" : "clock") }
                                    if item.important { Label("\(item.minutes) dk", systemImage: "bell.fill").foregroundStyle(accent) }
                                }.font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                    if let id = item.photoID, let file = try? Archive.photoURL(id),
                       let photo = UIImage(contentsOfFile: file.path) {
                        Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 148)
                            .accessibilityLabel("Toplantı fotoğrafı")
                    }
                    if let url = item.link {
                        Link(destination: url) { Label("Toplantıya katıl", systemImage: "video") }.font(.subheadline.bold())
                    }
                    if item.horizon == .near && item.active(at: tick) {
                        Button { Task { await board.showCard(item) } } label: {
                            Label("Canlı kartı göster", systemImage: "rectangle.inset.filled")
                        }.font(.footnote.bold()).padding(.leading, 8)
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }

    func enableAlerts() async {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]); board.refresh() }
            catch { board.message = error.localizedDescription }
        } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            await UIApplication.shared.open(url)
        }
    }
}

struct Editor: View {
    @EnvironmentObject var board: Board
    @Environment(\.dismiss) var dismiss
    @State private var item: Reminder
    @State private var finite: Bool
    @State private var until: Date
    init(item: Reminder) {
        _item = State(initialValue: item)
        _finite = State(initialValue: item.end != nil)
        _until = State(initialValue: item.end ?? item.start.addingTimeInterval(3600))
    }
    var invalid: Bool {
        item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (finite && until <= max(item.start, .now))
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Görev") {
                    TextField("Neyi hatırlamak istiyorsun?", text: $item.title, axis: .vertical)
                    Picker("Liste", selection: $item.horizon) {
                        ForEach(Horizon.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                }
                Section("Görünürlük") {
                    DatePicker("Başlangıç", selection: $item.start)
                    Toggle("Bitiş zamanı belirle", isOn: $finite)
                    if finite {
                        DatePicker("Bitiş", selection: $until)
                        if until <= max(item.start, .now) { Text("Gelecekte, başlangıçtan sonra bir bitiş seç.").font(.footnote) }
                    } else { Text("Yapıldı olarak işaretleyene kadar listede kalır.").font(.footnote) }
                }
                Section("Hatırlatma") {
                    Toggle("Önemli görev", isOn: $item.important)
                    if item.important {
                        Picker("Tekrar aralığı", selection: $item.minutes) {
                            ForEach([5, 15, 30, 60, 120, 1440], id: \.self) { Text("\($0) dakika").tag($0) }
                        }
                    }
                }
            }
            .navigationTitle("Görev").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        item.end = finite ? until : nil
                        do { try board.save(item); dismiss() } catch { board.message = error.localizedDescription }
                    }.disabled(invalid)
                }
            }
        }
    }
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
struct WakeMeta: AlarmMetadata {}
#endif

enum Wake {
    struct Entry: Codable, Identifiable { var id: UUID; var date: Date }
    private static let key = "wakeAlarms"

    static func list() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let all = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return all.filter { $0.date > .now }.sorted { $0.date < $1.date }
    }
    private static func store(_ entries: [Entry]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: key)
    }

    static func schedule(_ date: Date) async throws {
        let id = UUID()
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            let manager = AlarmManager.shared
            if manager.authorizationState == .notDetermined { _ = try await manager.requestAuthorization() }
            guard manager.authorizationState == .authorized else {
                throw NSError(domain: "Wake", code: 1, userInfo: [NSLocalizedDescriptionKey: "Alarm izni kapalı. Ayarlar > sh.tiforgot bölümünden alarm iznini aç."])
            }
            let alert = AlarmPresentation.Alert(title: "Uyan!", stopButton: AlarmButton(text: "Durdur", textColor: .black, systemImageName: "stop.fill"))
            let attributes = AlarmAttributes<WakeMeta>(presentation: AlarmPresentation(alert: alert), tintColor: accent)
            _ = try await manager.schedule(id: id, configuration: .alarm(schedule: .fixed(date), attributes: attributes))
            store(list() + [Entry(id: id, date: date)])
            return
        }
        #endif
        let content = UNMutableNotificationContent()
        content.title = "Uyan!"
        content.body = "sh.tiforgot alarmı"
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "wake|" + id.uuidString, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        store(list() + [Entry(id: id, date: date)])
    }

    static func cancel(_ id: UUID) {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { try? AlarmManager.shared.cancel(id: id) }
        #endif
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["wake|" + id.uuidString])
        store(list().filter { $0.id != id })
    }
}

struct WakeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: .now) ?? .now
    @State private var hours = 0
    @State private var minutes = 30
    @State private var alarms = Wake.list()
    @State private var error: String?

    private var target: Date {
        if mode == 1 { return .now.addingTimeInterval(Double(hours * 3600 + minutes * 60)) }
        let cal = Calendar.current
        let parts = cal.dateComponents([.hour, .minute], from: time)
        return cal.nextDate(after: .now, matching: parts, matchingPolicy: .nextTime) ?? time
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Nasıl", selection: $mode) {
                        Text("Saatte").tag(0)
                        Text("Süre sonra").tag(1)
                    }.pickerStyle(.segmented)
                    if mode == 0 {
                        DatePicker("Saat", selection: $time, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
                    } else {
                        HStack(spacing: 0) {
                            Picker("Saat", selection: $hours) { ForEach(0..<24) { Text("\($0) sa").tag($0) } }.pickerStyle(.wheel)
                            Picker("Dakika", selection: $minutes) { ForEach(0..<60) { Text("\($0) dk").tag($0) } }.pickerStyle(.wheel)
                        }.frame(height: 160)
                    }
                } footer: {
                    Text(Calendar.current.isDateInToday(target) ? "Bugün " : "Yarın ") + Text(target, format: .dateTime.hour().minute()) + Text(" çalacak.")
                }
                Section {
                    Button {
                        Task {
                            do { try await Wake.schedule(target); alarms = Wake.list(); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    } label: {
                        Label("Alarmı kur", systemImage: "alarm.fill").font(.headline).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                    }.listRowBackground(accent)
                        .disabled(mode == 1 && hours == 0 && minutes == 0)
                    if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                }
                if !alarms.isEmpty {
                    Section("Kurulu alarmlar") {
                        ForEach(alarms) { entry in
                            HStack {
                                Image(systemName: "alarm").foregroundStyle(accent)
                                Text(entry.date, format: .dateTime.weekday(.abbreviated).hour().minute())
                                Spacer()
                                Button("Sil", role: .destructive) { Wake.cancel(entry.id); alarms = Wake.list() }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Beni uyandır").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } } }
        }
    }
}
