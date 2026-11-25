import SwiftUI
import UserNotifications

private let ink = Color(red: 0.22, green: 0.20, blue: 0.57)
private let paper = Color(red: 0.97, green: 0.96, blue: 0.93)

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
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(tick, format: .dateTime.weekday(.wide).day().month(.wide))
                        .font(.subheadline.weight(.medium)).foregroundStyle(ink)
                    Text("sh.tiforgot").font(.system(size: 44, weight: .heavy, design: .rounded))
                    quickEntry
                    HStack {
                        Button("Toplantı ekle") {
                            let (draft, _) = MeetingForm.draft("")
                            invitation = nil
                            edit = draft
                        }
                        Spacer()
                        Button("Yıllık özel gün ekle") { newAnnual = AnnualDay() }
                    }.font(.subheadline.bold())
                    HStack {
                        Text("Toplantı daveti").font(.subheadline.bold())
                        Spacer()
                        PasteButton(payloadType: String.self) { strings in
                            let (item, parsed) = MeetingForm.draft(strings.joined(separator: "\n"))
                            invitation = parsed
                            edit = item
                        }
                    }
                    if let note = board.notificationNote {
                        VStack(alignment: .leading) {
                            Label(note, systemImage: "bell").font(.footnote)
                            Button("Bildirim ayarları") { Task { await enableAlerts() } }
                        }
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
                                    Text(item.title)
                                    Spacer()
                                    if item.canUndo(at: tick) {
                                        Button("Geri al") { undo(item.id) }
                                    } else { Text(item.done ? "Yapıldı" : "Süresi doldu").font(.caption) }
                                }.padding(.vertical, 5)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
            }
            .background(paper).foregroundStyle(.black)
            .safeAreaInset(edge: .bottom) {
                VStack {
                    if let recent = board.items.filter({ $0.canUndo(at: tick) }).max(by: { ($0.undoUntil ?? .distantPast) < ($1.undoUntil ?? .distantPast) }) {
                        HStack {
                            Text(recent.title + " · Yapıldı").lineLimit(1)
                            Spacer()
                            Button("Geri al") { undo(recent.id) }.fontWeight(.bold)
                        }.padding(.horizontal)
                    }
                    Button { invitation = nil; edit = Reminder() } label: {
                        Label("Görev ekle", systemImage: "plus").font(.headline)
                            .frame(maxWidth: .infinity).padding(7)
                    }.buttonStyle(.borderedProminent).tint(ink).padding()
                }.background(paper)
            }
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
        }.tint(ink)
    }

    var quickEntry: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Neyi hatırlamak istiyorsun?", text: $quickTitle)
                .textFieldStyle(.roundedBorder).focused($quickFocused)
                .accessibilityLabel("Hızlı görev adı")
            ViewThatFits(in: .horizontal) {
                HStack { quickButtons }
                VStack(alignment: .leading) { quickButtons }
            }
            .buttonStyle(.bordered)
            .disabled(quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @ViewBuilder var quickButtons: some View {
        Button("15 dk sonra") { quickSave(.now.addingTimeInterval(900)) }
        Button("1 saat sonra") { quickSave(.now.addingTimeInterval(3600)) }
        let evening = TurkeyCalendar.cal.nextDate(after: .now, matching: DateComponents(hour: 20, minute: 0), matchingPolicy: .nextTime)
        if let evening {
            Button(TurkeyCalendar.cal.isDateInToday(evening) ? "Bu akşam 20.00" : "Yarın 20.00") { quickSave(evening) }
        }
    }

    func quickSave(_ date: Date) {
        var item = Reminder()
        item.title = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !item.title.isEmpty else { return }
        item.start = date
        do { try board.save(item); quickTitle = ""; quickFocused = false }
        catch { board.message = error.localizedDescription }
    }

    func undo(_ id: UUID) {
        do { try board.undo(id) } catch { board.message = error.localizedDescription }
    }

    func section(_ title: String, _ items: [Reminder], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Text("\(items.count)").font(.caption.monospacedDigit()).foregroundStyle(ink)
            }
            if items.isEmpty { Text(empty).font(.subheadline).foregroundStyle(.secondary) }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button {
                            do { try board.complete(item.id) } catch { board.message = error.localizedDescription }
                        } label: { Image(systemName: "circle").font(.title2).frame(width: 44, height: 44) }
                        .accessibilityLabel("\(item.title), yapıldı olarak işaretle")
                        Button { invitation = nil; edit = item } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.headline).foregroundStyle(.black)
                                Text(item.eventTime, format: .dateTime.day().month().hour().minute()).font(.caption)
                                if item.important { Label("\(item.minutes) dakikada bir", systemImage: "bell.fill").font(.caption) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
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
                    .background(.white, in: RoundedRectangle(cornerRadius: 15))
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
