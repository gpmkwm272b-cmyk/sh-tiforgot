import SwiftUI
import UserNotifications
import PhotosUI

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
    init() { Demo.seed() }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $board.tab) {
                BoardView().tabItem { Label("Ana sayfa", systemImage: "house.fill") }.tag(0)
                CalendarScreen().tabItem { Label("Takvim", systemImage: "calendar") }.tag(1)
                StudyScreen().tabItem { Label("Çalışma programı", systemImage: "book.closed.fill") }.tag(2)
            }.environmentObject(board)
                .environment(\.calendar, TurkeyCalendar.cal)
                .environment(\.timeZone, TurkeyCalendar.cal.timeZone)
                .environment(\.locale, Locale(identifier: "tr_TR"))
                .onAppear {
                    board.load()
                    if let scene = Demo.scene { if scene == "calendar" { board.tab = 1 } else if scene == "study" { board.tab = 2 } else { board.quickAction = scene } }
                }
                .onChange(of: phase) { _, value in
                    if value == .active { board.load(); Task { await Gym.shared.refresh() } }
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
    @State private var showSettings = false
    @State private var photoPick: PhotosPickerItem?
    @State private var pendingPhoto: Data?
    @State private var reading = false
    @State private var newNote: NoteList?
    @State private var newDeadline: Deadline?
    @State private var showTour = false
    @State private var showGames = false
    @State private var showExit = false
    @State private var showGym = false
    @ObservedObject private var gym = Gym.shared
    @AppStorage("askedOldNag") private var askedOldNag = false
    private var oldNagMessage: String {
        let names = board.oldNaggingRoutines.map(\.title).joined(separator: ", ")
        return "Eski varsayılanla eklenen rutinlerin Yapıldı diyene kadar 30 dakikada bir hatırlatıyor: \(names). Kapatırsam bildirim merkezinde sabit kalırlar ama tekrar tekrar çalmazlar."
    }
    @State private var showCycle = false
    @State private var clearing = false
    @State private var viewingPhoto: PhotoBox?
    @State private var showPark = false
    @State private var park = ParkStore.read()
    @AppStorage("tourSeen") private var toured = false
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let state = gym.cardState { gymStrip(state) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tick, format: .dateTime.weekday(.wide).day().month(.wide))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        BrandLogo().frame(maxWidth: 300, alignment: .leading)
                        Text("by Artun of House KIRKER, First of His Name, Protector of the Epidermis, Master of Drug Mechanisms, Lord of Cytokines, Collector of Hobbies, King of Unfinished Projects, and the Forgetter of Everything")
                            .font(.custom("Bradley Hand", size: 14, relativeTo: .footnote))
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                    quickEntry
                    addStrip
                    toolRow
                    if let park { ParkCard(spot: park) { showPark = true } }
                    if let note = board.notificationNote, !Demo.enabled {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "bell.badge.fill").foregroundStyle(accent).font(.title3)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(note).font(.footnote)
                                Button("Bildirim ayarları") { Task { await enableAlerts() } }.font(.footnote.bold())
                            }
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 18))
                    }
                    let open = board.items.filter { !$0.done && ($0.end ?? .distantFuture) > tick }
                    let timed = open.filter { $0.horizon == .near }
                    let isToday = { (r: Reminder) in r.start <= tick || TurkeyCalendar.cal.isDateInToday(r.eventTime) }
                    // Routines have their own list, so "Bugün" holds one-off tasks only.
                    section("Bugün", timed.filter { isToday($0) && $0.repeats == nil }.sorted {
                        $0.important != $1.important ? $0.important : $0.eventTime < $1.eventTime
                    }, empty: "Bugün için bir işin yok. 🎉").id("today")
                    let routines = open.filter { $0.repeats != nil && $0.horizon == .near }.sorted { $0.eventTime < $1.eventTime }
                    if !routines.isEmpty { routineSection(routines) }
                    if board.cycle.enabled { CycleCard(log: board.cycle) { showCycle = true } }
                    DeadlinesSection()
                    NotesSection()
                    let upcoming = timed.filter { !isToday($0) && $0.repeats == nil }.sorted { $0.eventTime < $1.eventTime }
                    if !upcoming.isEmpty { section("Yaklaşanlar", upcoming, empty: "") }
                    let someday = open.filter { $0.horizon == .later }.sorted { $0.start < $1.start }
                    if !someday.isEmpty { section("Bir ara", someday, empty: "") }
                    let history = board.items.filter { $0.done || ($0.end ?? .distantFuture) <= tick }
                    if !history.isEmpty {
                        DisclosureGroup("Geçmiş (\(history.count))", isExpanded: $showArchive) {
                            ForEach(history) { item in
                                HStack(spacing: 10) {
                                    Image(systemName: item.done ? "checkmark.circle.fill" : "clock")
                                        .foregroundStyle(item.done ? accent : .secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title).strikethrough(item.done).foregroundStyle(.secondary).lineLimit(1)
                                        Text(item.done ? "Yapıldı" : "Süresi doldu").font(.caption2).foregroundStyle(.tertiary)
                                    }
                                    Spacer()
                                    Menu {
                                        Button { board.restore(item.id) } label: { Label("Geri yükle", systemImage: "arrow.uturn.backward") }
                                        Button(role: .destructive) { board.erase([item.id]) } label: { Label("Tamamen sil", systemImage: "trash") }
                                    } label: {
                                        Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(.secondary)
                                            .frame(width: 36, height: 36)
                                    }.accessibilityLabel("\(item.title) için seçenekler")
                                }.padding(.vertical, 4)
                            }
                            Button(role: .destructive) { clearing = true } label: {
                                Label("Geçmişi temizle", systemImage: "trash").font(.subheadline.bold())
                            }.padding(.top, 6)
                            .alert("Geçmişteki \(history.count) görev kalıcı olarak silinsin mi?", isPresented: $clearing) {
                                Button("Vazgeç", role: .cancel) {}
                                Button("Hepsini sil", role: .destructive) { board.erase(Set(history.map(\.id))) }
                            }
                        }.font(.headline).padding(16)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 12)
            }
            .onAppear { if Demo.scene == "today" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo("today", anchor: .top) } } }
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
                } else if let routine = board.routineUndo {
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                        Text(routine.before.title + " · Yapıldı").lineLimit(1)
                        Spacer()
                        Button("Geri al") { undo(routine.before.id) }.fontWeight(.bold).foregroundStyle(accent)
                    }.padding(14).foregroundStyle(.white)
                        .background(Color.black.opacity(0.88), in: Capsule())
                        .padding(.horizontal, 16).padding(.bottom, 8)
                }
            }
            .alert("30 dakikada bir hatırlatan rutinler", isPresented: Binding(
                get: { !askedOldNag && board.message == nil && !board.oldNaggingRoutines.isEmpty },
                set: { if !$0 { askedOldNag = true } })) {
                Button("Tekrarları kapat") {
                    board.stopNagging(Set(board.oldNaggingRoutines.map(\.id)))
                    askedOldNag = true
                }
                Button("Kalsın", role: .cancel) { askedOldNag = true }
            } message: {
                Text(oldNagMessage)
            }
            .sheet(isPresented: $showWake) { WakeSheet() }
            .sheet(isPresented: $showPark, onDismiss: { park = ParkStore.read() }) { ParkSheet() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in park = ParkStore.read() }
            .sheet(item: $newNote) { NoteEditor(note: $0) }
            .sheet(item: $newDeadline) { DeadlineEditor(deadline: $0) }
            .sheet(isPresented: $showGames) { GamesHub().environmentObject(board) }
            .sheet(isPresented: $showExit) { ExitSheet().environmentObject(board) }
            .sheet(isPresented: $showGym) { GymSheet().environmentObject(board) }
            .onChange(of: board.openGym, initial: true) { _, open in if open { showGym = true; board.openGym = false } }
            .onChange(of: board.openExit, initial: true) { _, open in if open { showExit = true; board.openExit = false } }
            .sheet(isPresented: $showCycle, onDismiss: { board.cycleChanged() }) { CycleScreen().environmentObject(board) }
            .fullScreenCover(item: $viewingPhoto) { box in PhotoViewer(image: box.image) }
            .onChange(of: board.openedNote, initial: true) { _, id in
                guard let id else { return }
                board.openedNote = nil
                newNote = board.notes.first { $0.id == id }
                if newNote == nil { board.message = "Bu liste silinmiş." }
            }
            .onChange(of: board.quickAction, initial: true) { _, action in
                guard let action else { return }
                board.quickAction = nil
                switch action {
                case "add": quickFocused = true
                case "wake": showWake = true
                case "lists": if board.notes.isEmpty { newNote = NoteList() }
                case "park": showPark = true
                case "tour": showTour = true
                case "routine": edit = board.items.first { $0.kind == .skin }
                case "list": newNote = board.notes.first
                default: break
                }
            }
            .sheet(isPresented: $showSettings, onDismiss: { board.cycleChanged() }) { SettingsSheet().environmentObject(board) }
            .onChange(of: board.openSettings, initial: true) { _, open in if open { showSettings = true; board.openSettings = false } }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showTour = true } label: { Image(systemName: "questionmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Nasıl kullanılır")
                    Button { showSettings = true } label: { Image(systemName: "gearshape.fill").foregroundStyle(.secondary) }.accessibilityLabel("Ayarlar")
                }
            }
            .fullScreenCover(isPresented: $showTour) { TourView { toured = true } }
            .onAppear { if !toured { showTour = true } }
            .sheet(item: $newAnnual) { AnnualEditor(day: $0) }
            .sheet(item: $edit) { item in
                if item.meeting == true {
                    MeetingForm(item: item, confirmed: invitation.map { $0.dates.count == 1 } ?? true, invitation: invitation, photo: pendingPhoto, finish: { edit = nil; pendingPhoto = nil; board.load() }, cancel: { edit = nil; pendingPhoto = nil })
                } else { Editor(item: item) }
            }
            .onChange(of: board.openedItem, initial: true) { _, opened in
                guard let opened else { return }
                invitation = nil
                edit = opened
                board.openedItem = nil
            }
            .alert("Shoot, I Forgot", isPresented: Binding(get: { board.tab == 0 && board.message != nil }, set: { if !$0 { board.message = nil } })) {
                Button("Tamam") { board.message = nil }
            } message: { Text(board.message ?? "") }
            .task(id: photoPick) { if let photoPick { await readScreenshot(photoPick) } }
            .task(id: board.items) {
                while !Task.isCancelled {
                    tick = .now
                    // Untimed routines join the day card at the chosen start of the day, so wake then too.
                    let next = board.items.flatMap { [$0.start, $0.end, $0.undoUntil, $0.allDay == true ? $0.allDayStart(board.calendarPrefs) : nil].compactMap { $0 } }.filter { $0 > tick }.min()
                    let delay = min(3600, max(0.1, next?.timeIntervalSince(tick) ?? 3600))
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    board.load()
                }
            }
            // "Today" must follow the clock: the sleep above pauses while the app is in the background,
            // so a tick from yesterday kept showing as done today.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in tick = .now }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                tick = .now
                board.load()
            }
        }.tint(accent)
    }

    var quickEntry: some View {
        VStack(alignment: .leading, spacing: 6) {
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
            let parsed = QuickParse(quickTitle)
            if !quickTitle.isEmpty, parsed.date != nil || parsed.isAlarm || parsed.pinned || parsed.repeats != nil || parsed.important {
                // Live preview of what the command will do.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if parsed.isAlarm { chip("alarm.fill", "Alarm") }
                        if let date = parsed.date {
                            chip("clock.fill", date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                        }
                        if let rule = parsed.repeats { chip("repeat", rule.title) }
                        if parsed.pinned { chip("pin.fill", "Sabit") }
                        if parsed.important { chip("bell.fill", "Önemli") }
                        if !parsed.title.isEmpty { Text(parsed.title).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                    }.padding(.horizontal, 16)
                }
            } else if quickTitle.isEmpty {
                Text("Örnek: “yarın 15.00 dişçi”, “akşam 9 spor sabitle”, “yarın 7 alarm”")
                    .font(.footnote).foregroundStyle(.tertiary).padding(.leading, 16)
            }
        }
    }

    func chip(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.caption.bold()).foregroundStyle(.black)
            .padding(.horizontal, 9).padding(.vertical, 4).background(accent, in: Capsule())
    }

    // A recognised time saves straight away; otherwise the editor opens to pick one.
    func openQuick() {
        let parsed = QuickParse(quickTitle.trimmingCharacters(in: .whitespacesAndNewlines))
        // "alarm" with no time opens the alarm screen instead of an empty task.
        if parsed.isAlarm && parsed.date == nil {
            quickTitle = ""; quickFocused = false; showWake = true
            return
        }
        // "yarın 7 alarm" sets a wake-up alarm instead of a task.
        if parsed.isAlarm, let date = parsed.date {
            quickTitle = ""; quickFocused = false
            Task {
                var entry = Wake.Entry()
                let parts = TurkeyCalendar.cal.dateComponents([.hour, .minute], from: date)
                entry.hour = parts.hour ?? 7; entry.minute = parts.minute ?? 0
                if parsed.repeats == .daily { entry.days = Array(1...7) }
                else if parsed.repeats == .weekdays { entry.days = [2, 3, 4, 5, 6] }
                else { entry.date = date }
                do {
                    try await Wake.schedule(entry)
                    board.message = "⏰ Alarm kuruldu: " + date.formatted(.dateTime.weekday(.wide).hour().minute())
                } catch { board.message = error.localizedDescription }
            }
            return
        }
        var item = Reminder()
        item.title = parsed.title
        item.pinned = parsed.pinned ? true : nil
        item.important = parsed.important
        item.repeats = parsed.repeats
        if parsed.repeats != nil {
            // Routines are pinned until done; "önemli" in the text turns on the repeat reminders.
            item.kind = .other
            item.pinned = true
            item.minutes = 30
            if parsed.date == nil {
                // "her gün vitamin": no time given, so it stays pinned all day without a timed alert.
                item.allDay = true
                item.start = TurkeyCalendar.cal.startOfDay(for: .now)
                // "önemli" without a time nags from 09.00, not from midnight.
                if item.important { item.alertAt = TurkeyCalendar.cal.date(bySettingHour: 9, minute: 0, second: 0, of: item.start) }
                if !item.title.isEmpty {
                    quickTitle = ""; quickFocused = false
                    do { try board.save(item) } catch { board.message = error.localizedDescription }
                    return
                }
            }
        }
        guard !item.title.isEmpty || parsed.date == nil else { return }
        quickTitle = ""; quickFocused = false
        if let date = parsed.date, !item.title.isEmpty {
            item.start = date
            do {
                try board.save(item)
                if parsed.pinned && date <= .now { Task { await board.showCard(item) } }
            } catch { board.message = error.localizedDescription }
            return
        }
        item.start = .now.addingTimeInterval(3600)
        invitation = nil
        edit = item
    }

    /// Everything that creates something, in one swipeable row.
    var addStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chipButton("Rutin", "repeat") {
                    // A routine is pinned until done; no time and no nagging unless chosen.
                    var item = Reminder()
                    item.repeats = .daily
                    item.pinned = true
                    item.allDay = true
                    item.minutes = 30
                    item.start = TurkeyCalendar.cal.startOfDay(for: .now)
                    invitation = nil; pendingPhoto = nil; edit = item
                }
                chipButton("Toplantı", "video.fill") {
                    let (draft, _) = MeetingForm.draft("")
                    invitation = nil; pendingPhoto = nil
                    edit = draft
                }
                chipButton("Liste", "list.bullet") { newNote = NoteList() }
                chipButton("Deadline", "hourglass") { newDeadline = Deadline(due: defaultDue()) }
                PhotosPicker(selection: $photoPick, matching: .images) {
                    chipLabel(reading ? "Okunuyor…" : "Fotoğraftan", "text.viewfinder")
                }.buttonStyle(.plain)
                PasteButton(payloadType: String.self) { strings in
                    let (item, parsed) = MeetingForm.draft(strings.joined(separator: "\n"))
                    invitation = parsed
                    pendingPhoto = nil
                    edit = item
                }.labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(.secondary)
            }.padding(.horizontal, 2)
        }
    }

    /// Tools that are used now and then: small icons in one row.
    var toolRow: some View {
        HStack(spacing: 10) {
            toolButton("YGWB", "dumbbell.fill") { showGym = true }
            toolButton("Uyandır", "alarm.fill") { showWake = true }
            toolButton("Cepler", "key.fill") { showExit = true }
            toolButton("Park", "car.fill") { showPark = true }
            toolButton("Oyunlar", "gamecontroller.fill") { showGames = true }
        }
    }

    func chipButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { chipLabel(title, icon) }.buttonStyle(.plain)
    }

    func chipLabel(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).font(.subheadline.bold())
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            .overlay(Capsule().stroke(accent.opacity(0.6), lineWidth: 1))
    }

    func toolButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.headline).foregroundStyle(.black)
                    .frame(width: 44, height: 44).background(accent, in: RoundedRectangle(cornerRadius: 13))
                Text(title).font(.caption2.bold()).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }

    func tile(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { tileLabel(title, icon) }.buttonStyle(.plain)
    }

    func tileLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.headline).foregroundStyle(.black)
                .frame(width: 34, height: 34).background(accent, in: RoundedRectangle(cornerRadius: 10))
            Text(title).font(.subheadline.bold()).foregroundStyle(.primary)
            Spacer(minLength: 0)
        }.padding(12).frame(maxWidth: .infinity, minHeight: 64)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    /// Reads a meeting screenshot and opens the form with link, time and photo filled in.
    func readScreenshot(_ pick: PhotosPickerItem) async {
        reading = true
        defer { reading = false; photoPick = nil }
        guard let raw = try? await pick.loadTransferable(type: Data.self) else {
            board.message = "Fotoğraf açılamadı."; return
        }
        let (item, parsed) = MeetingForm.draft(await MeetingForm.readText(from: raw))
        pendingPhoto = MeetingForm.jpeg(from: raw)
        invitation = parsed
        edit = item
    }

    /// A running YGWB session at the very top: its timer and the same button as the card.
    func gymStrip(_ s: GymCard.ContentState) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text((s.sport ? "🏋️ " : "📚 ") + s.title).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(1)
                Text(s.anchor, style: .timer).font(.system(size: 30, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(s.resting ? Color.cyan : accent)
                Text(s.detail).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                Task { await gym.perform(s.resting ? "work" : "cooldown") }
            } label: {
                Text(s.resting ? "BAŞLA" : "COOL\nDOWN").font(.caption.weight(.black)).multilineTextAlignment(.center)
                    .foregroundStyle(.black).frame(width: 70, height: 70)
                    .background(s.resting ? Color.cyan : accent, in: Circle())
            }.buttonStyle(.plain)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 20))
        .contentShape(Rectangle())
        .onTapGesture { showGym = true }
    }

    func undo(_ id: UUID) {
        do { try board.undo(id) } catch { board.message = error.localizedDescription }
    }

    /// Overview of routines with the next time and how many of the last 7 days were done.
    func routineSection(_ routines: [Reminder]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Rutinlerim").font(.title3.bold())
            VStack(spacing: 0) {
                ForEach(Array(routines.enumerated()), id: \.element.id) { index, item in
                    Group {
                        HStack(spacing: 12) {
                            // Due routines get a done circle here, now that "Bugün" no longer repeats them.
                            // Done for today (and no more times today): a tick; otherwise the done circle.
                            if !(item.doneLog?.last.map { TurkeyCalendar.cal.isDate($0, inSameDayAs: tick) } ?? false)
                                || (item.allDay != true && TurkeyCalendar.cal.isDate(item.start, inSameDayAs: tick)) {
                                Button {
                                    do { try board.complete(item.id) } catch { board.message = error.localizedDescription }
                                } label: {
                                    Image(systemName: "circle").font(.title2.weight(.semibold))
                                        .foregroundStyle(item.important ? accent : Color.secondary)
                                        .frame(width: 32, height: 42)
                                }.buttonStyle(.plain).accessibilityLabel("\(item.title), yapıldı olarak işaretle")
                            } else {
                                // Tapping the tick takes today's "Yapıldı" back.
                                Button {
                                    do { try board.uncomplete(item.id) } catch { board.message = error.localizedDescription }
                                } label: {
                                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(accent.opacity(0.6))
                                        .frame(width: 32, height: 42)
                                }.buttonStyle(.plain).accessibilityLabel("\(item.title), bugün yapıldı; geri almak için dokun")
                            }
                            Text(item.kind?.emoji ?? "🔁").font(.title2)
                                .frame(width: 42, height: 42).background(accent.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.headline).foregroundStyle(.primary).lineLimit(1)
                                HStack(spacing: 6) {
                                    if let slots = item.times, slots.count > 1 {
                                        Text(slots.sorted().map { String(format: "%02d.%02d", $0 / 60, $0 % 60) }.joined(separator: " · "))
                                    } else {
                                        if item.allDay == true { Text("Gün boyu") } else { Text(item.eventTime, format: .dateTime.hour().minute()) }
                                    }
                                    if let rule = item.repeatTitle { Text("· " + rule) }
                                }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                let done = item.doneDays()
                                HStack(spacing: 3) {
                                    ForEach(0..<7, id: \.self) { i in
                                        Circle().fill(i < done ? accent : Color(.tertiarySystemFill)).frame(width: 6, height: 6)
                                    }
                                }
                                Text("\(done)/7 gün").font(.caption2.bold()).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 10).padding(.horizontal, 14).contentShape(Rectangle())
                            .background(Color(.secondarySystemGroupedBackground))
                    }
                    // A tap opens it; a swipe only reveals Düzenle/Sil (a Button would fire on swipe too).
                    .onTapGesture { invitation = nil; edit = item }
                    .contextMenu {
                        Button { invitation = nil; edit = item } label: { Label("Düzenle", systemImage: "pencil") }
                        Button(role: .destructive) { withAnimation { board.erase([item.id]) } } label: { Label("Rutini sil", systemImage: "trash") }
                    }
                    .swipeToReveal(edit: { invitation = nil; edit = item }, delete: { withAnimation { board.erase([item.id]) } })
                    if index < routines.count - 1 { Divider().padding(.leading, 68) }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
        }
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
                                Text((item.kind.map { $0.emoji + " " } ?? "") + item.title).font(.headline).foregroundStyle(.primary)
                                HStack(spacing: 8) {
                                    if let place = item.place {
                                        Label((item.onLeave ?? false ? "Ayrılınca · " : "Varınca · ") + place.name, systemImage: "mappin")
                                    } else if item.allDay == true {
                                        Label("Gün boyu", systemImage: "sun.max")
                                    } else if item.horizon == .near {
                                        Label { Text(item.eventTime, format: .dateTime.day().month().hour().minute()) }
                                            icon: { Image(systemName: item.meeting == true ? "video" : "clock") }
                                    }
                                    if let rule = item.repeatTitle { Label(rule, systemImage: "repeat") }
                                    if item.important { Label(Reminder.everyText(item.minutes), systemImage: "bell.fill").foregroundStyle(accent) }
                                }.font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                    if let id = item.photoID, let file = try? Archive.photoURL(id),
                       let photo = UIImage(contentsOfFile: file.path) {
                        Button { viewingPhoto = PhotoBox(image: photo) } label: {
                            HStack(spacing: 8) {
                                Image(uiImage: photo).resizable().scaledToFill().frame(width: 36, height: 36)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                Text("Fotoğrafı gör").font(.footnote.bold())
                            }
                        }.buttonStyle(.plain).foregroundStyle(accent).padding(.leading, 8)
                            .accessibilityLabel("Toplantı fotoğrafını aç")
                    }
                    if let url = item.link {
                        Link(destination: url) { Label("Toplantıya katıl", systemImage: "video") }.font(.subheadline.bold())
                    }
                    if item.pinned == true {
                        Label("Bildirim merkezinde sabit", systemImage: "pin.fill")
                            .font(.footnote.bold()).foregroundStyle(.secondary).padding(.leading, 8)
                    } else if !item.done && (item.end ?? .distantFuture) > tick {
                        Button { Task { await board.showCard(item) } } label: {
                            Label("Bildirim merkezine sabitle", systemImage: "pin.fill")
                        }.font(.footnote.bold()).padding(.leading, 8)
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                    .contextMenu {
                        Button { invitation = nil; edit = item } label: { Label("Düzenle", systemImage: "pencil") }
                        Button(role: .destructive) { withAnimation { board.erase([item.id]) } } label: {
                            Label(item.repeats != nil ? "Rutini sil" : "Görevi sil", systemImage: "trash")
                        }
                    }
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
    @State private var pickingPlace = false
    @State private var deleting = false
    @State private var newSlot = TurkeyCalendar.cal.date(bySettingHour: 22, minute: 0, second: 0, of: .now) ?? .now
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
                    // Routines always have a time, so the "no time" switch is only for one-off tasks.
                    if item.repeats == nil {
                        Toggle(isOn: Binding(get: { item.horizon == .later }, set: { item.horizon = $0 ? .later : .near })) {
                            VStack(alignment: .leading) {
                                Text("Saati yok")
                                Text("“Bir ara” listesinde durur, hatırlatma gelmez").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if item.horizon == .near && item.place == nil {
                Section("Zaman") {
                    if item.repeats != nil {
                        Toggle(isOn: Binding(get: { item.allDay != true }, set: { on in
                            item.allDay = on ? nil : true
                            if on {
                                item.start = TurkeyCalendar.cal.nextDate(after: .now, matching: DateComponents(hour: 9, minute: 0), matchingPolicy: .nextTime) ?? .now
                            } else { item.times = nil }
                        })) {
                            VStack(alignment: .leading) {
                                Text("Saat belirle")
                                Text(item.allDay == true ? "Saatsiz: gün boyu bildirim merkezinde durur, saatli hatırlatma gelmez" : "O saatte bir kez hatırlatırım")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if item.allDay != true || item.repeats == nil {
                        DatePicker("Ne zaman", selection: $item.start)
                    } else {
                        DatePicker("Başlangıç günü", selection: $item.start, displayedComponents: .date)
                    }
                    Toggle("Bitiş zamanı belirle", isOn: $finite)
                    if finite {
                        DatePicker("Bitiş", selection: $until)
                        if until <= max(item.start, .now) { Text("Gelecekte, başlangıçtan sonra bir bitiş seç.").font(.footnote) }
                    } else { Text("Yapıldı olarak işaretleyene kadar listede kalır.").font(.footnote) }
                }
                }
                Section {
                    Button { pickingPlace = true } label: {
                        HStack {
                            Label(item.place?.name ?? "Konum ekle", systemImage: item.place == nil ? "mappin.and.ellipse" : "mappin.circle.fill")
                            Spacer()
                            if item.place != nil { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    if item.place != nil {
                        Picker("Ne zaman", selection: Binding(get: { item.onLeave ?? false }, set: { item.onLeave = $0 })) {
                            Text("Varınca").tag(false)
                            Text("Ayrılınca").tag(true)
                        }.pickerStyle(.segmented)
                        Button("Konumu kaldır", role: .destructive) { item.place = nil; item.onLeave = nil }
                    }
                } header: { Text("Konum") } footer: {
                    if item.place != nil { Text("Saat yerine bu yere varınca ya da ayrılınca hatırlatır. Her seferinde hatırlatması için Tekrar’dan bir seçenek seç.") }
                }
                .sheet(isPresented: $pickingPlace) { PlacePicker { item.place = $0; if item.onLeave == nil { item.onLeave = false } } }
                // Repeating, pinning and important reminders need a time; "Bir ara" has none.
                if item.horizon == .near {
                Section("Tekrar") {
                    Picker("Tekrarla", selection: $item.repeats) {
                        Text("Tekrarlama").tag(Recurrence?.none)
                        ForEach(Recurrence.allCases, id: \.self) { Text($0.title).tag(Recurrence?.some($0)) }
                    }
                    // A task that becomes a routine is pinned to Notification Center unless turned off.
                    .onChange(of: item.repeats) { old, new in
                        if old == nil, new != nil, item.pinned == nil { item.pinned = true }
                    }
                    if item.repeats == .everyDays {
                        Stepper(value: Binding(get: { item.repeatDays ?? 2 }, set: { item.repeatDays = $0 }), in: 2...365) {
                            Text("Her \(item.repeatDays ?? 2) günde bir").font(.headline)
                        }
                        HStack {
                            ForEach([2, 3, 5, 10, 15], id: \.self) { n in
                                Button("\(n)") { item.repeatDays = n }
                                    .buttonStyle(.bordered).tint((item.repeatDays ?? 2) == n ? accent : .secondary)
                            }
                        }.font(.footnote.bold())
                    }
                    if item.repeats != nil {
                        Text("Yapıldı dediğinde görev bir sonraki zamana taşınır.").font(.footnote)
                    }
                }
                if item.repeats != nil {
                    Section {
                        Picker("Tür", selection: Binding(get: { item.kind ?? .other }, set: { item.kind = $0 })) {
                            ForEach(RoutineKind.allCases, id: \.self) { Text($0.emoji + " " + $0.title).tag($0) }
                        }
                        if item.allDay != true {
                        let slots = (item.times ?? []).sorted()
                        if !slots.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(slots, id: \.self) { minutes in
                                        HStack(spacing: 4) {
                                            Text(String(format: "%02d.%02d", minutes / 60, minutes % 60)).font(.subheadline.bold().monospacedDigit())
                                            Button { item.times = slots.filter { $0 != minutes } } label: {
                                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                            }.buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(accent.opacity(0.25), in: Capsule())
                                    }
                                }
                            }
                        }
                        HStack {
                            DatePicker("Saat ekle", selection: $newSlot, displayedComponents: .hourAndMinute)
                            Button {
                                let parts = TurkeyCalendar.cal.dateComponents([.hour, .minute], from: newSlot)
                                let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                                var all = Set(item.times ?? [])
                                if all.isEmpty {
                                    let first = TurkeyCalendar.cal.dateComponents([.hour, .minute], from: item.start)
                                    all.insert((first.hour ?? 9) * 60 + (first.minute ?? 0))
                                }
                                all.insert(minutes)
                                item.times = all.sorted()
                            } label: { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(accent) }
                                .buttonStyle(.plain).accessibilityLabel("Saati ekle")
                        }
                        }
                        TextField("Adımlar (ör. Temizleyici → Serum → Nemlendirici)", text: Binding(get: { item.steps ?? "" }, set: { item.steps = $0.isEmpty ? nil : $0 }), axis: .vertical)
                    } header: { Text("Rutin") } footer: {
                        Text(item.allDay == true ? "Günde birkaç kez mi? Yukarıdan saat belirle, sonra saat ekle."
                             : (item.times ?? []).isEmpty ? "Günde birden fazla kez mi? Saat ekle; her saat için ayrı hatırlatırım." : "Her saat için ayrı hatırlatırım. Adımlar bildirimde görünür.")
                    }
                }
                if item.place == nil {
                Section {
                    Toggle(isOn: Binding(get: { item.pinned ?? false }, set: { item.pinned = $0 })) {
                        Label("Bildirim merkezinde sabit tut", systemImage: "pin.fill")
                    }
                } footer: {
                    if item.pinned == true { Text("Günü gelince kilit ekranında ve bildirim merkezinde sabit durur, Yapıldı diyene kadar kalkmaz.") }
                }
                }
                if item.place == nil {
                    Section {
                        Toggle("Önemli: yapılana kadar tekrar hatırlat", isOn: $item.important)
                        if item.important {
                            Picker("Ne sıklıkla", selection: $item.minutes) {
                                ForEach([5, 15, 30, 60, 120, 1440], id: \.self) { Text(Reminder.everyText($0)).tag($0) }
                            }
                        }
                    } header: { Text("Hatırlatma") } footer: {
                        Text(item.allDay == true && item.repeats != nil
                             ? (item.important ? "Sabah 09.00’dan itibaren Yapıldı diyene kadar bu aralıkla hatırlatır." : "Saatli hatırlatma gelmez; bildirim merkezinde sabit durur.")
                             : (item.important ? "Saati gelince hatırlatır, Yapıldı diyene kadar bu aralıkla tekrarlar." : "Saati gelince bir kez hatırlatır."))
                    }
                }
                }
                if board.items.contains(where: { $0.id == item.id }) {
                    Section {
                        Button(role: .destructive) { deleting = true } label: {
                            Label(item.repeats != nil ? "Rutini sil" : "Görevi sil", systemImage: "trash")
                        }
                    }
                }
            }
            .alert(item.repeats != nil ? "Bu rutin ve gelecek tüm tekrarları silinsin mi?" : "Bu görev silinsin mi?",
                   isPresented: $deleting) {
                Button("Vazgeç", role: .cancel) {}
                Button("Sil", role: .destructive) { board.erase([item.id]); dismiss() }
            }
            .navigationTitle("Görev").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        item.end = finite ? until : nil
                        if item.horizon == .later { item.start = .now; item.end = nil; item.repeats = nil; item.important = false; item.pinned = nil }
                        if item.place != nil { item.start = min(item.start, .now); item.alertAt = nil }
                        if item.repeats == nil { item.allDay = nil }
                        if item.allDay == true {
                            // Pinned from the start of its day; an important one nags from 09.00.
                            let cal = TurkeyCalendar.cal
                            item.start = cal.startOfDay(for: item.start)
                            item.times = nil
                            item.alertAt = item.important ? cal.date(bySettingHour: 9, minute: 0, second: 0, of: item.start) : nil
                        }
                        if let slots = item.times?.sorted(), !slots.isEmpty, item.repeats != nil {
                            let cal = TurkeyCalendar.cal
                            let today = cal.startOfDay(for: .now)
                            let candidates = slots.map { today.addingTimeInterval(Double($0 * 60)) } + slots.map { today.addingTimeInterval(Double($0 * 60 + 86_400)) }
                            if let next = candidates.first(where: { $0 > .now }) { item.start = next; item.alertAt = nil }
                        }
                        do { try board.save(item); dismiss() } catch { board.message = error.localizedDescription }
                    }.disabled(invalid)
                }
            }
        }
    }
}


/// The "SHOOT, I FORGOT" wordmark: white heavy letters with a black outline, a yellow dot,
/// a yellow underline under "FORGOT" and three yellow sparks, drawn in code so it scales.
struct BrandLogo: View {
    private let yellow = Color(red: 1, green: 0.78, blue: 0.05)

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 0) {
            outlined("SHOOT")
            outlined(",", fill: yellow)
            outlined(" I ")
            outlined("FORGOT")
                .overlay(alignment: .bottom) {
                    Capsule().fill(yellow).frame(height: 5).overlay(Capsule().stroke(.black, lineWidth: 1.5))
                        .padding(.horizontal, 4).offset(y: 7)
                }
                .overlay(alignment: .topTrailing) { sparks.offset(x: 14, y: -10) }
        }
        .padding(.trailing, 16).padding(.top, 8).padding(.bottom, 8)
        .lineLimit(1).minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Shoot, I Forgot")
    }

    private func outlined(_ text: String, fill: Color = .white) -> some View {
        let font = Font.system(size: 34, weight: .black, design: .rounded).italic()
        return ZStack {
            ForEach(0..<8, id: \.self) { i in
                let angle = Double(i) / 8 * 2 * .pi
                Text(text).font(font).foregroundStyle(.black).offset(x: cos(angle) * 2.5, y: sin(angle) * 2.5)
            }
            Text(text).font(font).foregroundStyle(fill)
        }
    }

    private var sparks: some View {
        ZStack {
            ForEach([-50.0, -20.0, 10.0], id: \.self) { deg in
                Capsule().fill(yellow).frame(width: 4, height: 11)
                    .overlay(Capsule().stroke(.black, lineWidth: 1))
                    .offset(y: -9).rotationEffect(.degrees(deg + 40))
            }
        }
    }
}
