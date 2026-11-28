import SwiftUI
import UserNotifications
import UniformTypeIdentifiers
import AppIntents
import EventKit
import WidgetKit
import CoreLocation
import MapKit
#if canImport(AlarmKit)
import AlarmKit
#endif

// MARK: - Wake-up alarms

enum Wake {
    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID()
        var hour = 7
        var minute = 0
        /// Calendar weekdays (1 = Sunday … 7 = Saturday). Empty means a one-off alarm.
        var days: [Int] = []
        var date: Date?

        var summary: String {
            if days.isEmpty { return "Bir kez" }
            let set = Set(days)
            if set == [2, 3, 4, 5, 6] { return "Hafta içi" }
            if set == [1, 7] { return "Hafta sonu" }
            if set.count == 7 { return "Her gün" }
            let names = ["Paz", "Pzt", "Sal", "Çar", "Per", "Cum", "Cmt"]
            return days.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { names[$0 - 1] }.joined(separator: " ")
        }
    }

    private static let key = "wakeAlarms"

    static func list() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let all = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return all.filter { !$0.days.isEmpty || ($0.date ?? .distantPast) > .now }
            .sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }
    private static func store(_ entries: [Entry]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: key)
    }

    static func schedule(_ entry: Entry) async throws {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            let manager = AlarmManager.shared
            if manager.authorizationState == .notDetermined { _ = try await manager.requestAuthorization() }
            guard manager.authorizationState == .authorized else {
                throw NSError(domain: "Wake", code: 1, userInfo: [NSLocalizedDescriptionKey: "Alarm izni kapalı. Ayarlar > Sh.t I Forgot bölümünden alarm iznini aç."])
            }
            let schedule: Alarm.Schedule
            if let date = entry.date, entry.days.isEmpty {
                schedule = .fixed(date)
            } else {
                let all: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
                schedule = .relative(.init(time: .init(hour: entry.hour, minute: entry.minute),
                                           repeats: .weekly(entry.days.sorted().map { all[$0 - 1] })))
            }
            let alert = AlarmPresentation.Alert(
                title: "Uyan!",
                stopButton: AlarmButton(text: "Durdur", textColor: .black, systemImageName: "stop.fill"),
                secondaryButton: AlarmButton(text: "10 dk ertele", textColor: .black, systemImageName: "zzz"),
                secondaryButtonBehavior: .countdown)
            let presentation = AlarmPresentation(alert: alert, countdown: AlarmPresentation.Countdown(title: "Alarm ertelendi"))
            let attributes = AlarmAttributes<WakeMeta>(presentation: presentation, metadata: WakeMeta(), tintColor: accent)
            let configuration = AlarmManager.AlarmConfiguration<WakeMeta>(
                countdownDuration: Alarm.CountdownDuration(preAlert: nil, postAlert: 600),
                schedule: schedule, attributes: attributes)
            _ = try await manager.schedule(id: entry.id, configuration: configuration)
            store(list() + [entry])
            return
        }
        #endif
        let content = UNMutableNotificationContent()
        content.title = "Uyan!"
        content.body = "Sh.t I Forgot alarmı"
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        if entry.days.isEmpty, let date = entry.date {
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            try await center.add(UNNotificationRequest(identifier: "wake|\(entry.id.uuidString)|0", content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        } else {
            for day in entry.days {
                let parts = DateComponents(hour: entry.hour, minute: entry.minute, weekday: day)
                try await center.add(UNNotificationRequest(identifier: "wake|\(entry.id.uuidString)|\(day)", content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: true)))
            }
        }
        store(list() + [entry])
    }

    static func cancel(_ entry: Entry) {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { try? AlarmManager.shared.cancel(id: entry.id) }
        #endif
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: (0...7).map { "wake|\(entry.id.uuidString)|\($0)" })
        store(list().filter { $0.id != entry.id })
    }
}

struct WakeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: .now) ?? .now
    @State private var hours = 0
    @State private var minutes = 30
    @State private var days: Set<Int> = []
    @State private var alarms = Wake.list()
    @State private var error: String?
    private let weekOrder = [2, 3, 4, 5, 6, 7, 1]
    private let letters = [1: "P", 2: "P", 3: "S", 4: "Ç", 5: "P", 6: "C", 7: "C"]

    private var target: Date {
        if mode == 1 { return .now.addingTimeInterval(Double(hours * 3600 + minutes * 60)) }
        let cal = Calendar.current
        return cal.nextDate(after: .now, matching: cal.dateComponents([.hour, .minute], from: time), matchingPolicy: .nextTime) ?? time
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
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Tekrar").font(.subheadline.bold())
                            HStack(spacing: 6) {
                                ForEach(weekOrder, id: \.self) { day in
                                    let on = days.contains(day)
                                    Button { if on { days.remove(day) } else { days.insert(day) } } label: {
                                        Text(letters[day]!).font(.subheadline.bold())
                                            .frame(maxWidth: .infinity, minHeight: 38)
                                            .foregroundStyle(on ? Color.black : Color.primary)
                                            .background(on ? accent : Color(.tertiarySystemFill), in: Circle())
                                    }.buttonStyle(.plain)
                                }
                            }
                            HStack {
                                Button("Hafta içi") { days = [2, 3, 4, 5, 6] }
                                Button("Her gün") { days = Set(1...7) }
                                Button("Bir kez") { days = [] }
                            }.font(.footnote.bold()).buttonStyle(.borderless)
                        }
                    } else {
                        HStack(spacing: 0) {
                            Picker("Saat", selection: $hours) { ForEach(0..<24) { Text("\($0) sa").tag($0) } }.pickerStyle(.wheel)
                            Picker("Dakika", selection: $minutes) { ForEach(0..<60) { Text("\($0) dk").tag($0) } }.pickerStyle(.wheel)
                        }.frame(height: 160)
                    }
                } footer: {
                    if mode == 0 && !days.isEmpty {
                        Text("Seçtiğin günlerde ") + Text(time, format: .dateTime.hour().minute()) + Text(" çalacak.")
                    } else {
                        Text(Calendar.current.isDateInToday(target) ? "Bugün " : "Yarın ") + Text(target, format: .dateTime.hour().minute()) + Text(" çalacak. Çalarken 10 dk erteleyebilirsin.")
                    }
                }
                Section {
                    Button {
                        Task {
                            var entry = Wake.Entry()
                            let parts = Calendar.current.dateComponents([.hour, .minute], from: mode == 0 ? time : target)
                            entry.hour = parts.hour ?? 7
                            entry.minute = parts.minute ?? 0
                            entry.days = mode == 0 ? Array(days) : []
                            if entry.days.isEmpty { entry.date = target }
                            do { try await Wake.schedule(entry); alarms = Wake.list(); dismiss() }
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
                                VStack(alignment: .leading) {
                                    Text(String(format: "%02d.%02d", entry.hour, entry.minute)).font(.title2.bold().monospacedDigit())
                                    Text(entry.summary).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Sil", role: .destructive) { Wake.cancel(entry); alarms = Wake.list() }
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

// MARK: - Backup

struct BackupFile: Codable {
    var version = 1
    var created = Date()
    var items: [Reminder]
    var calendar: CalendarPreferences
    var notes: [NoteList]? = nil
    var deadlines: [Deadline]? = nil
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }

    static func current() throws -> BackupDocument {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return BackupDocument(data: try encoder.encode(BackupFile(items: try Archive.read(), calendar: try CalendarPreferences.read(), notes: try? NoteStore.read(), deadlines: DeadlineStore.read())))
    }

    static func restore(from url: URL) throws -> Int {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(BackupFile.self, from: Data(contentsOf: url))
        try Archive.change { items in
            let known = Set(items.map(\.id))
            items += backup.items.filter { !known.contains($0.id) }
            return nil
        }
        var prefs = try CalendarPreferences.read()
        let known = Set(prefs.annual.map(\.id))
        prefs.annual += backup.calendar.annual.filter { !known.contains($0.id) }
        prefs.overrides.merge(backup.calendar.overrides) { current, _ in current }
        try prefs.save()
        if let notes = backup.notes {
            var current = (try? NoteStore.read()) ?? []
            let knownNotes = Set(current.map { $0.id })
            current += notes.filter { !knownNotes.contains($0.id) }
            try NoteStore.write(current)
        }
        if let deadlines = backup.deadlines {
            var current = DeadlineStore.read()
            let known = Set(current.map { $0.id })
            current += deadlines.filter { !known.contains($0.id) }
            try DeadlineStore.write(current)
        }
        return backup.items.count + backup.calendar.annual.count
    }
}

struct SettingsSheet: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var exporting = false
    @State private var importing = false
    @State private var document: BackupDocument?
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        do { document = try BackupDocument.current(); exporting = true }
                        catch { note = "Yedek hazırlanamadı. " + error.localizedDescription }
                    } label: { Label("Yedek al", systemImage: "square.and.arrow.up") }
                    Button { importing = true } label: { Label("Yedeği geri yükle", systemImage: "square.and.arrow.down") }
                } header: { Text("Yedekleme") } footer: {
                    Text("Görevlerin ve yıllık günlerin tek bir dosyaya kaydedilir. Dosyayı iCloud Drive’a koyarsan uygulamayı silsen bile geri yükleyebilirsin. Geri yükleme mevcut kayıtları silmez, eksikleri ekler.")
                }
                if let note { Text(note).font(.footnote) }
                Section {
                    Text("Siri’ye “Sh.t I Forgot görev ekle” de, sonra görevi söyle. “yarın 15.00 dişçi” gibi saatli de söyleyebilirsin.")
                        .font(.footnote)
                } header: { Text("Siri") }
            }
            .navigationTitle("Ayarlar").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Kapat") { dismiss() } }
            .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                          defaultFilename: "ShtIForgot-yedek-" + Date.now.formatted(.iso8601.year().month().day())) { result in
                if case .success = result { note = "Yedek kaydedildi." }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let count = try BackupDocument.restore(from: result.get())
                    board.load()
                    note = "Yedek yüklendi (\(count) kayıt)."
                } catch { note = "Yedek okunamadı. " + error.localizedDescription }
            }
        }
    }
}

// MARK: - Siri

struct AddTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Görev ekle"
    static var description = IntentDescription("Yeni bir görev ekler.")
    @Parameter(title: "Görev", requestValueDialog: "Neyi hatırlatayım?") var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let parsed = QuickParse(text)
        var item = Reminder()
        item.title = parsed.title.isEmpty ? text : parsed.title
        item.start = parsed.date ?? .now
        try Board.shared.save(item)
        await Board.shared.settle()
        if let date = parsed.date {
            return .result(dialog: "\(item.title) eklendi, \(date.formatted(.dateTime.weekday(.wide).hour().minute())) hatırlatırım.")
        }
        return .result(dialog: "\(item.title) eklendi.")
    }
}

struct ForgotShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddTaskIntent(), phrases: [
            "\(.applicationName) görev ekle",
            "\(.applicationName) hatırlat",
            "\(.applicationName) ile hatırlat"
        ], shortTitle: "Görev ekle", systemImageName: "plus.circle.fill")
        AppShortcut(intent: SaveParkingIntent(), phrases: [
            "\(.applicationName) park yerini kaydet",
            "\(.applicationName) arabayı kaydet"
        ], shortTitle: "Park yerini kaydet", systemImageName: "car.fill")
    }
}

// MARK: - iPhone calendar

@MainActor
final class PhoneCalendar: ObservableObject {
    static let shared = PhoneCalendar()
    private let store = EKEventStore()
    @Published private(set) var events: [EKEvent] = []
    @Published private(set) var allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess

    func enable() async -> Bool {
        do { allowed = try await store.requestFullAccessToEvents() } catch { allowed = false }
        return allowed
    }

    func load(year: Int) {
        guard allowed else { events = []; return }
        let cal = TurkeyCalendar.cal
        let start = TurkeyCalendar.date(year, 1, 1)
        let end = cal.date(byAdding: .year, value: 1, to: start)!
        events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
    }

    func events(on day: Date) -> [EKEvent] {
        let cal = TurkeyCalendar.cal
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        return events.filter { $0.startDate < end && $0.endDate > start }
    }
}

// MARK: - Note lists


struct NotesSection: View {
    @EnvironmentObject private var board: Board
    @State private var open: Set<UUID> = []
    @State private var editing: NoteList?

    var body: some View {
        if !board.notes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Listelerim").font(.title3.bold())
                    Spacer()
                    Button { editing = NoteList() } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                        .accessibilityLabel("Yeni liste")
                }
                ForEach(board.notes) { note in
                    HStack(spacing: 12) {
                        Image(systemName: "list.bullet.rectangle.fill").font(.title3).foregroundStyle(accent)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(note.title.isEmpty ? "Adsız liste" : note.title).font(.headline).foregroundStyle(.primary).lineLimit(1)
                                if let place = note.place {
                                    Label(place.name, systemImage: "mappin").font(.caption2.bold()).foregroundStyle(accent)
                                } else if let at = note.remindAt, at > .now {
                                    Label { Text(at, format: .dateTime.day().month().hour().minute()) } icon: { Image(systemName: "bell.fill") }
                                        .font(.caption2.bold()).foregroundStyle(accent)
                                }
                            }
                            Text(note.body.isEmpty ? "Boş" : note.body.replacingOccurrences(of: "\n", with: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                    .contentShape(Rectangle())
                    // A tap (not a swipe) opens the list.
                    .onTapGesture { editing = note }
                    .swipeToReveal(edit: { editing = note }, delete: { withAnimation { board.deleteNote(note.id) } })
                }
            }
            .sheet(item: $editing) { NoteEditor(note: $0) }
        }
    }
}

struct NoteEditor: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var note: NoteList
    @State private var deleting = false
    @FocusState private var bodyFocused: Bool
    @State private var pickingPlace = false
    init(note: NoteList) { _note = State(initialValue: note) }

    private var reminderBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let place = note.place {
                HStack {
                    Label(place.name, systemImage: "mappin.circle.fill").font(.subheadline.bold())
                    Spacer()
                    Button { note.place = nil; note.onLeave = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                }
                Picker("Ne zaman", selection: Binding(get: { note.onLeave ?? false }, set: { note.onLeave = $0 })) {
                    Text("Varınca").tag(false)
                    Text("Ayrılınca").tag(true)
                }.pickerStyle(.segmented)
            } else if note.remindAt != nil {
                HStack {
                    DatePicker("🔔 Hatırlat", selection: Binding(get: { note.remindAt ?? .now }, set: { note.remindAt = $0 }))
                        .font(.subheadline.bold())
                    Button { note.remindAt = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "bell").foregroundStyle(.secondary)
                    Text("Hatırlat").font(.subheadline.bold())
                    Spacer()
                    Button {
                        let cal = TurkeyCalendar.cal
                        note.remindAt = cal.nextDate(after: .now, matching: DateComponents(hour: 18, minute: 0), matchingPolicy: .nextTime)
                    } label: { Label("Saat", systemImage: "clock") }
                    Button { pickingPlace = true } label: { Label("Konum", systemImage: "mappin") }
                }.buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                TextField("Liste adı (ör. Market)", text: $note.title)
                    .font(.title2.bold()).padding(.horizontal, 20).padding(.top, 12)
                TextEditor(text: $note.body)
                    .focused($bodyFocused)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 15)
                    .overlay(alignment: .topLeading) {
                        if note.body.isEmpty {
                            Text("Süt\nYumurta\nEkmek…").foregroundStyle(.tertiary)
                                .padding(.horizontal, 20).padding(.top, 8).allowsHitTesting(false)
                        }
                    }
                reminderBar
            }
            .sheet(isPresented: $pickingPlace) { PlacePicker { note.place = $0; note.remindAt = nil; if note.onLeave == nil { note.onLeave = false } } }
            .navigationTitle("Liste").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") { board.saveNote(note); dismiss() }
                        .disabled(note.title.trimmingCharacters(in: .whitespaces).isEmpty && note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if board.notes.contains(where: { $0.id == note.id }) {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Listeyi sil", role: .destructive) { deleting = true }
                    }
                }
            }
            .confirmationDialog("Bu liste silinsin mi?", isPresented: $deleting) {
                Button("Sil", role: .destructive) { board.deleteNote(note.id); dismiss() }
            }
            .onAppear { if !note.title.isEmpty && !Demo.enabled { bodyFocused = true } }
        }
    }
}

// MARK: - Places

enum SavedPlaces {
    private static let key = "savedPlaces"
    static func all() -> [Place] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let places = try? JSONDecoder().decode([Place].self, from: data) else { return [] }
        return places
    }
    static func save(_ places: [Place]) { UserDefaults.standard.set(try? JSONEncoder().encode(places), forKey: key) }
}

@MainActor
final class LocationGrabber: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation?, Never>?
    override init() { super.init(); manager.delegate = self }

    func ask() { if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } }

    func current() async -> CLLocation? {
        ask()
        return await withCheckedContinuation { continuation in
            waiting?.resume(returning: nil)
            waiting = continuation
            manager.requestLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let location = locations.last
        Task { @MainActor in self.waiting?.resume(returning: location); self.waiting = nil }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.waiting?.resume(returning: nil); self.waiting = nil }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            if status == .denied || status == .restricted { self.waiting?.resume(returning: nil); self.waiting = nil }
            self.objectWillChange.send()
        }
    }
}

struct PlacePicker: View {
    @Environment(\.dismiss) private var dismiss
    let choose: (Place) -> Void
    @StateObject private var grabber = LocationGrabber()
    @State private var places = SavedPlaces.all()
    @State private var newName = ""
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var busy = false
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Form {
                if !places.isEmpty {
                    Section("Kayıtlı yerler") {
                        ForEach(places) { place in
                            Button { choose(place); dismiss() } label: {
                                Label(place.name, systemImage: icon(place.name)).foregroundStyle(.primary)
                            }
                        }.onDelete { offsets in places.remove(atOffsets: offsets); SavedPlaces.save(places) }
                    }
                }
                Section {
                    TextField("Yer adı (ör. Ev, İş, Spor salonu)", text: $newName)
                    Button {
                        Task {
                            busy = true
                            defer { busy = false }
                            guard let location = await grabber.current() else {
                                note = "Konum alınamadı. Ayarlar > Sh.t I Forgot > Konum bölümünden izin ver."
                                return
                            }
                            add(name: newName, at: location.coordinate)
                        }
                    } label: {
                        Label(busy ? "Konum alınıyor…" : "Şu an bulunduğum yeri kaydet", systemImage: "location.fill")
                    }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                } header: { Text("Yeni yer") } footer: {
                    Text("Ev için evdeyken, iş için işteyken bu düğmeye basman yeterli.")
                }
                Section("Adres ara") {
                    TextField("Adres veya mekân", text: $query).onSubmit(search)
                        .submitLabel(.search)
                    ForEach(results, id: \.self) { item in
                        Button {
                            let name = newName.trimmingCharacters(in: .whitespaces).isEmpty ? (item.name ?? "Yer") : newName
                            add(name: name, at: item.placemark.coordinate)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.name ?? "Yer").foregroundStyle(.primary)
                                Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let note { Text(note).font(.footnote).foregroundStyle(.red) }
            }
            .navigationTitle("Yer seç").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } } }
            .onAppear { grabber.ask() }
        }
    }

    private func icon(_ name: String) -> String {
        let lower = name.lowercased(with: Locale(identifier: "tr_TR"))
        if lower.contains("ev") { return "house.fill" }
        if lower.contains("iş") || lower.contains("ofis") { return "briefcase.fill" }
        if lower.contains("spor") { return "dumbbell.fill" }
        return "mappin.circle.fill"
    }

    private func add(name: String, at coordinate: CLLocationCoordinate2D) {
        let place = Place(name: name.trimmingCharacters(in: .whitespaces), latitude: coordinate.latitude, longitude: coordinate.longitude)
        places.append(place)
        SavedPlaces.save(places)
        choose(place)
        dismiss()
    }

    private func search() {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        Task {
            results = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
            note = results.isEmpty ? "Sonuç bulunamadı." : nil
        }
    }
}

// MARK: - Welcome tour

struct TourPage: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let text: String
    var example: String? = nil
}

enum Tour {
    static let pages: [TourPage] = [
        TourPage(icon: "hand.wave.fill", title: "Welcome",
                 text: "Unuttuğun her şey için tek yer. Birkaç sayfada neler yapabileceğini göstereyim."),
        TourPage(icon: "pencil.line", title: "Yaz, gerisini bana bırak",
                 text: "Saati, günü ve ne istediğini yaz; ben anlarım. Virgül gerekmez. Alarm, sabitle, önemli, her gün gibi kelimelerle komut da verebilirsin.",
                 example: "yarın 15.00 dişçi\nakşam 9 spor sabitle\nyarın 7 alarm\nher gün 22.00 cilt bakımı önemli"),
        TourPage(icon: "repeat", title: "Rutinler",
                 text: "İlaç, cilt bakımı, spor… Her gün, birkaç günde bir ya da günde birkaç kez (sabah 08.00, akşam 22.00). Adımları yaz, son 7 günü takip et."),
        TourPage(icon: "alarm.fill", title: "Beni uyandır",
                 text: "Bir saat ya da süre seç, gerçek alarm gibi çalsın. Hafta içi her gün tekrarlayabilir, 10 dk erteleyebilirsin."),
        TourPage(icon: "text.viewfinder", title: "Toplantılar",
                 text: "Davetin ekran görüntüsünü ver; bağlantıyı ve saati okurum. Sabah özet, 30 dk önce uyarı gelir."),
        TourPage(icon: "mappin.and.ellipse", title: "Bir yere varınca",
                 text: "“İşten çıkınca yemeğini al” gibi. Saat yerine bir yere varınca ya da ayrılınca hatırlatırım."),
        TourPage(icon: "list.bullet.rectangle.fill", title: "Listeler",
                 text: "Market, hediye fikirleri, okunacaklar… Serbestçe yaz, basınca açılsın. İstersen bir saatte ya da markete varınca listeyi bildirimle gösteririm."),
        TourPage(icon: "hourglass", title: "Deadline'lar",
                 text: "Proje, teslim, başvuru… Deadline'ı gir, adımlara böl. Kaç gün kaldığını gösteririm; 1 hafta, 3 gün ve 1 gün önce hatırlatırım."),
        TourPage(icon: "clock.arrow.circlepath", title: "Ertele, uğraşma",
                 text: "Bildirime basılı tut: 10 dk, 1 saat, akşam 20.00 ya da yarın sabah. Uygulamayı açmana gerek yok."),
        TourPage(icon: "car.fill", title: "Arabam nerede?",
                 text: "Park yerini tek dokunuşla kaydet. Kat ve numara için not yaz ya da fotoğraf çek. Dönerken yürüyerek yol tarifi al."),
        TourPage(icon: "car.badge.gearshape", title: "Otomatik park kaydı",
                 text: "Arabanın Bluetooth’u ya da CarPlay’i kopunca yerini kendim kaydedebilirim. Bir kez kurman yeter:",
                 example: "Kestirmeler uygulaması → Otomasyon → +\n“Bluetooth” (ya da CarPlay) → arabanı seç\n“Bağlantı kesilince” → Hemen çalıştır\nEylem: “Park yerini kaydet”"),
        TourPage(icon: "tray.full.fill", title: "Geçmiş",
                 text: "Yaptığın işler Geçmiş’te durur. ⋯ ile geri yükle ya da tamamen sil."),
        TourPage(icon: "calendar", title: "Takvim ve özel günler",
                 text: "Bayramlar, tatiller, doğum günlerin ve görevlerin tek takvimde. Doğum günlerini 2 gün ve 1 gün önce, pazar akşamı da haftanın özetini hatırlatırım."),
        TourPage(icon: "pin.fill", title: "Hep gözünün önünde",
                 text: "Bir görevi bildirim merkezine sabitle. Kontrol Merkezi’ne düğme ekle ya da Siri’ye “Sh.t I Forgot görev ekle” de."),
        TourPage(icon: "externaldrive.fill", title: "Kayıtların sende",
                 text: "Her şey sadece bu telefonda durur. Ayarlar’dan yedek alıp iCloud Drive’a koyabilirsin.")
    ]
}

struct TourView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    var finish: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Geç") { close() }.font(.subheadline.bold()).foregroundStyle(.secondary)
                    .opacity(index == Tour.pages.count - 1 ? 0 : 1)
            }.padding(.horizontal, 24).padding(.top, 16)
            TabView(selection: $index) {
                ForEach(Array(Tour.pages.enumerated()), id: \.offset) { offset, page in
                    VStack(spacing: 22) {
                        Spacer()
                        if offset == 0 {
                            Image("Logo").resizable().scaledToFit().frame(maxWidth: 280)
                        }
                        Image(systemName: page.icon).font(.system(size: 44, weight: .bold)).foregroundStyle(.black)
                            .frame(width: 96, height: 96).background(accent, in: RoundedRectangle(cornerRadius: 28))
                        Text(page.title).font(.title.bold()).multilineTextAlignment(.center)
                        if offset == 0 {
                            Text("…unless you forgot, of course").font(.custom("Bradley Hand", size: 17, relativeTo: .callout))
                                .foregroundStyle(.secondary).padding(.top, -14)
                        }
                        Text(page.text).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        if let example = page.example {
                            Text(example).font(.callout.monospaced()).multilineTextAlignment(.center)
                                .padding(14).frame(maxWidth: .infinity)
                                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                        }
                        Spacer()
                        Spacer()
                    }.padding(.horizontal, 32).tag(offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            HStack(spacing: 6) {
                ForEach(0..<Tour.pages.count, id: \.self) { i in
                    Capsule().fill(i == index ? accent : Color(.tertiarySystemFill))
                        .frame(width: i == index ? 22 : 7, height: 7)
                }
            }.animation(.snappy, value: index).padding(.bottom, 20)
            Button {
                if index < Tour.pages.count - 1 { withAnimation { index += 1 } } else { close() }
            } label: {
                Text(index == 0 ? "Başlayalım" : (index == Tour.pages.count - 1 ? "Hadi başlayalım" : "Devam"))
                    .font(.headline).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).padding(.vertical, 16)
                    .background(accent, in: RoundedRectangle(cornerRadius: 18))
            }.padding(.horizontal, 24).padding(.bottom, 24)
        }
        .background(Color(.systemBackground))
    }

    private func close() { finish(); dismiss() }
}

// MARK: - Swipe actions outside of List

private struct SwipeReveal: ViewModifier {
    let edit: () -> Void
    let delete: () -> Void
    @State private var offset: CGFloat = 0
    @State private var start: CGFloat = 0
    private let width: CGFloat = 148

    func body(content: Content) -> some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 8) {
                action("Düzenle", "pencil", accent, .black) { close(); edit() }
                action("Sil", "trash.fill", .red, .white) { close(); delete() }
            }
            .opacity(offset < -8 ? 1 : 0)
            content
                .offset(x: offset)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 20)
                        .onChanged { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            offset = min(0, max(-width - 30, start + value.translation.width))
                        }
                        .onEnded { value in
                            withAnimation(.snappy) {
                                offset = (start + value.translation.width) < -width / 2 ? -width : 0
                                start = offset
                            }
                        }
                )
                .overlay { if offset != 0 { Color.white.opacity(0.001).onTapGesture { close() } } }
        }
    }

    private func close() { withAnimation(.snappy) { offset = 0; start = 0 } }

    private func action(_ title: String, _ icon: String, _ tint: Color, _ ink: Color, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.headline)
                Text(title).font(.caption2.bold())
            }.foregroundStyle(ink).frame(width: 70).frame(maxHeight: .infinity)
                .background(tint, in: RoundedRectangle(cornerRadius: 18))
        }.buttonStyle(.plain)
    }
}

extension View {
    func swipeToReveal(edit: @escaping () -> Void, delete: @escaping () -> Void) -> some View {
        modifier(SwipeReveal(edit: edit, delete: delete))
    }
}

// MARK: - Parking

enum Parking {
    @MainActor static func save(note: String = "", photo: Data? = nil, remindAt: Date? = nil, keepExisting: Bool = false) async -> ParkSpot {
        var spot = ParkSpot()
        if keepExisting, let old = ParkStore.read() { spot.note = old.note; spot.hasPhoto = old.hasPhoto }
        if !note.isEmpty { spot.note = note }
        if photo != nil { spot.hasPhoto = true }
        spot.remindAt = remindAt
        if let location = await LocationGrabber().current() {
            spot.latitude = location.coordinate.latitude
            spot.longitude = location.coordinate.longitude
        }
        try? ParkStore.write(spot, photo: photo)
        return spot
    }

    static func openDirections(_ spot: ParkSpot) {
        guard let lat = spot.latitude, let lon = spot.longitude else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)))
        item.name = "Arabam"
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }
}

struct SaveParkingIntent: AppIntent {
    static var title: LocalizedStringResource = "Park yerini kaydet"
    static var description = IntentDescription("Arabanın şu anki yerini kaydeder.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let spot = await Parking.save()
        Board.shared.refresh()
        return .result(dialog: spot.latitude == nil ? "Park saatini kaydettim ama konumu alamadım." : "Park yerini kaydettim.")
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    let done: (Data?) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void
        init(done: @escaping (Data?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let image = info[.originalImage] as? UIImage
            done(image?.jpegData(compressionQuality: 0.9).flatMap { MeetingForm.jpeg(from: $0) })
            picker.dismiss(animated: true)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil); picker.dismiss(animated: true) }
    }
}

struct ParkSheet: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var spot = ParkStore.read()
    @State private var note = ParkStore.read()?.note ?? ""
    @State private var photo: Data?
    @State private var camera = false
    @State private var busy = false
    @State private var remind = false
    @State private var remindAt = Date.now.addingTimeInterval(7200)
    @State private var showAuto = false

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)").font(.caption.bold()).foregroundStyle(.black)
                .frame(width: 22, height: 22).background(accent, in: Circle())
            Text(text).font(.subheadline)
        }
    }

    private var storedPhoto: UIImage? {
        if let photo { return UIImage(data: photo) }
        guard spot?.hasPhoto == true, let url = try? ParkStore.photoURL() else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let spot {
                    Section {
                        if let lat = spot.latitude, let lon = spot.longitude {
                            let point = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                            Map(initialPosition: .region(MKCoordinateRegion(center: point, latitudinalMeters: 400, longitudinalMeters: 400))) {
                                Marker("Arabam", systemImage: "car.fill", coordinate: point).tint(accent)
                                UserAnnotation()
                            }
                            .frame(height: 220).listRowInsets(EdgeInsets())
                            Button { Parking.openDirections(spot) } label: {
                                Label("Yürüyerek yol tarifi", systemImage: "figure.walk").font(.headline)
                            }
                        } else {
                            Label("Konum alınamadı", systemImage: "location.slash").foregroundStyle(.secondary)
                        }
                        Label { Text(spot.saved, format: .relative(presentation: .named)) + Text(" park edildi") }
                            icon: { Image(systemName: "clock") }
                    } header: { Text("Arabam burada") }
                }
                Section {
                    TextField("Not (ör. B2 kat, 47 numara, mavi bölüm)", text: $note, axis: .vertical)
                    if let image = storedPhoto {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Button { camera = true } label: {
                        Label(storedPhoto == nil ? "Fotoğraf çek" : "Fotoğrafı yenile", systemImage: "camera.fill")
                    }
                } header: { Text("Kat, numara, fotoğraf") } footer: {
                    Text("Otoparktaki kat ya da sütun numarasının fotoğrafını çekmek en garantisi.")
                }
                Section {
                    DisclosureGroup(isExpanded: $showAuto) {
                        VStack(alignment: .leading, spacing: 8) {
                            step(1, "Aşağıdaki düğmeyle Kestirmeler’i aç, alttan **Otomasyon**’a dokun.")
                            step(2, "Sağ üstteki **+** → **Bluetooth** (ya da **CarPlay**) → arabanı seç.")
                            step(3, "**Bağlantı kesilince** ve **Hemen Çalıştır**’ı seç, İleri’ye dokun.")
                            step(4, "Arama kutusuna **Park yerini kaydet** yaz, seç ve bitir.")
                        }.padding(.vertical, 4)
                        Button {
                            if let url = URL(string: "shortcuts://") { UIApplication.shared.open(url) }
                        } label: {
                            Label("Kestirmeler’i aç", systemImage: "arrow.up.forward.app.fill").font(.headline)
                        }
                    } label: {
                        Label("Otomatik kaydı kur", systemImage: "car.badge.gearshape").font(.subheadline.bold())
                    }
                } footer: {
                    Text("Bir kez kurarsın; arabadan her indiğinde park yerin kendiliğinden kaydedilir.")
                }
                Section {
                    Toggle("Park süresi hatırlatması", isOn: $remind)
                    if remind { DatePicker("Hatırlat", selection: $remindAt, in: Date.now...) }
                }
                Section {
                    Button {
                        Task {
                            busy = true
                            spot = await Parking.save(note: note, photo: photo, remindAt: remind ? remindAt : nil, keepExisting: true)
                            busy = false
                            board.refresh()
                            dismiss()
                        }
                    } label: {
                        Label(busy ? "Konum alınıyor…" : (spot == nil ? "Park yerini kaydet" : "Buraya yeniden kaydet"), systemImage: "car.fill")
                            .font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }.listRowBackground(accent).disabled(busy)
                    if spot != nil {
                        Button("Arabayı aldım, kaydı sil", role: .destructive) {
                            try? ParkStore.write(nil)
                            spot = nil
                            board.refresh()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Park yeri").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } } }
            .sheet(isPresented: $camera) { CameraPicker { if let data = $0 { photo = data } }.ignoresSafeArea() }
            .onAppear {
                if let at = spot?.remindAt, at > .now { remind = true; remindAt = at }
            }
        }
    }
}

struct ParkCard: View {
    let spot: ParkSpot
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "car.fill").font(.headline).foregroundStyle(.black)
                    .frame(width: 40, height: 40).background(accent, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Arabam burada").font(.headline).foregroundStyle(.primary)
                    Text(spot.note.isEmpty ? spot.saved.formatted(.relative(presentation: .named)) : spot.note)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if spot.latitude != nil {
                    Button { Parking.openDirections(spot) } label: {
                        Image(systemName: "figure.walk").font(.headline).foregroundStyle(.black)
                            .frame(width: 40, height: 40).background(accent.opacity(0.35), in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel("Yol tarifi")
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
        }.buttonStyle(.plain)
    }
}

// MARK: - Screenshot demo (only when launched with -screenshots)

enum Demo {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-screenshots") }
    static var scene: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-scene"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func seed() {
        guard enabled else { return }
        UserDefaults.standard.set(true, forKey: "tourSeen")
        let cal = TurkeyCalendar.cal
        let now = Date.now
        let today = cal.startOfDay(for: now)
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            cal.date(bySettingHour: hour, minute: minute, second: 0, of: cal.date(byAdding: .day, value: dayOffset, to: today)!)!
        }
        var items: [Reminder] = []
        var dentist = Reminder(); dentist.title = "Dişçi randevusu"; dentist.start = now.addingTimeInterval(-600); dentist.important = true; dentist.minutes = 30
        items.append(dentist)
        var meeting = Reminder(); meeting.title = "Tasarım toplantısı"; meeting.meeting = true
        meeting.meetingAt = at(0, 15); meeting.start = today; meeting.alertAt = at(0, 14, 30)
        meeting.link = URL(string: "https://zoom.us/j/123456789")
        items.append(meeting)
        var skin = Reminder(); skin.title = "Cilt bakımı"; skin.repeats = .daily; skin.kind = .skin; skin.pinned = true
        skin.times = [8 * 60, 22 * 60]; skin.start = at(0, 22); skin.steps = "Temizleyici → Serum → Nemlendirici"
        skin.doneLog = (1...6).map { at(-$0, 22) }
        items.append(skin)
        var protein = Reminder(); protein.title = "Protein tozu"; protein.repeats = .daily; protein.kind = .sport; protein.start = at(0, 18)
        protein.important = true; protein.doneLog = [1, 2, 3, 5].map { at(-$0, 18) }
        items.append(protein)
        var retinoid = Reminder(); retinoid.title = "Retinoid krem"; retinoid.repeats = .everyDays; retinoid.repeatDays = 2; retinoid.kind = .medicine
        retinoid.start = at(1, 22); retinoid.doneLog = [1, 3, 5].map { at(-$0, 22) }
        items.append(retinoid)
        var food = Reminder(); food.title = "Yemeğini al"; food.start = now.addingTimeInterval(-3600)
        food.place = Place(name: "İş", latitude: 41.0766, longitude: 29.0129); food.onLeave = true
        items.append(food)
        var mom = Reminder(); mom.title = "Annemi ara"; mom.start = at(1, 19); items.append(mom)
        var bill = Reminder(); bill.title = "Elektrik faturasını öde"; bill.start = at(3, 10); items.append(bill)
        var bike = Reminder(); bike.title = "Yeni bisiklet modellerine bak"; bike.horizon = .later; items.append(bike)
        _ = try? Archive.change { all in all = items; return nil }

        try? NoteStore.write([
            NoteList(title: "Market", body: "Süt\nYumurta\nAvokado\nYulaf\nKahve", place: Place(name: "Market", latitude: 41.07, longitude: 29.01), onLeave: false),
            NoteList(title: "Hediye fikirleri", body: "Deniz: plak çalar\nAnnem: kaşmir şal")
        ])
        var prefs = CalendarPreferences()
        var friend = AnnualDay(); friend.name = "Deniz"; friend.date = cal.date(byAdding: .year, value: -28, to: at(5, 9))!
        prefs.annual = [friend]
        try? prefs.save()
        var park = ParkSpot(); park.latitude = 40.9819; park.longitude = 28.8209; park.note = "B2 kat · 47 numara · mavi bölüm"
        park.saved = now.addingTimeInterval(-5400)
        try? ParkStore.write(park)
        var thesis = Deadline(title: "Tez teslimi", due: at(9, 17))
        thesis.steps = [Deadline.Step(title: "Literatür taraması", done: true), Deadline.Step(title: "Taslak", due: at(4, 9)), Deadline.Step(title: "Son okuma", due: at(8, 9))]
        try? DeadlineStore.write([thesis])
    }
}

// MARK: - Deadlines

extension Deadline {
    var tint: Color {
        let left = daysLeft()
        if left <= 3 { return .red }
        if left <= 7 { return .orange }
        return accent
    }
    var countdown: String {
        let left = daysLeft()
        if left < 0 { return "\(-left) gün geçti" }
        if left == 0 { return "Bugün son gün" }
        if left == 1 { return "Yarın son gün" }
        return "\(left) gün kaldı"
    }
}

struct DeadlinesSection: View {
    @EnvironmentObject private var board: Board
    @State private var editing: Deadline?

    var body: some View {
        let open = board.deadlines.filter { $0.finished == nil }
        if !open.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Deadline'lar").font(.title3.bold())
                    Spacer()
                    Button { editing = Deadline(due: defaultDue()) } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                        .accessibilityLabel("Yeni deadline")
                }
                ForEach(open) { deadline in
                    DeadlineCard(deadline: deadline).contentShape(Rectangle()).onTapGesture { editing = deadline }
                        .buttonStyle(.plain)
                        .swipeToReveal(edit: { editing = deadline }, delete: { withAnimation { board.deleteDeadline(deadline.id) } })
                }
            }
            .sheet(item: $editing) { DeadlineEditor(deadline: $0) }
            .onChange(of: board.openedDeadline, initial: true) { _, id in
                guard let id else { return }
                board.openedDeadline = nil
                editing = board.deadlines.first { $0.id == id }
            }
        }
    }
}

func defaultDue() -> Date {
    let cal = TurkeyCalendar.cal
    return cal.date(bySettingHour: 18, minute: 0, second: 0, of: cal.date(byAdding: .day, value: 7, to: .now)!)!
}

struct DeadlineCard: View {
    let deadline: Deadline
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "hourglass").font(.headline).foregroundStyle(.black)
                    .frame(width: 40, height: 40).background(deadline.tint, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(deadline.title.isEmpty ? "Adsız" : deadline.title).font(.headline).foregroundStyle(.primary).lineLimit(1)
                    Text(deadline.due, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(deadline.countdown).font(.subheadline.bold()).foregroundStyle(deadline.tint == accent ? Color.primary : deadline.tint)
            }
            if !deadline.steps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: deadline.progress).tint(deadline.tint)
                    let next = deadline.steps.first { !$0.done }
                    Text(next.map { "Sıradaki: " + $0.title } ?? "Bütün adımlar tamam 🎉")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }
}

struct DeadlineEditor: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var deadline: Deadline
    @State private var newStep = ""
    @State private var deleting = false
    init(deadline: Deadline) { _deadline = State(initialValue: deadline) }

    private var isNew: Bool { !board.deadlines.contains { $0.id == deadline.id } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Ne için? (ör. Tez teslimi)", text: $deadline.title)
                    DatePicker("Deadline", selection: $deadline.due)
                } footer: {
                    Text("1 hafta, 3 gün ve 1 gün önce, bir de günün sabahı hatırlatırım.")
                }
                Section {
                    ForEach($deadline.steps) { $step in
                        HStack(spacing: 12) {
                            Button { step.done.toggle() } label: {
                                Image(systemName: step.done ? "checkmark.circle.fill" : "circle")
                                    .font(.title3).foregroundStyle(step.done ? accent : .secondary)
                            }.buttonStyle(.plain)
                            VStack(alignment: .leading, spacing: 4) {
                                TextField("Adım", text: $step.title).strikethrough(step.done)
                                if let due = step.due {
                                    HStack {
                                        DatePicker("Tarih", selection: Binding(get: { due }, set: { step.due = $0 }), displayedComponents: .date)
                                            .labelsHidden().font(.caption)
                                        Button { step.due = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                            .buttonStyle(.plain)
                                    }
                                } else {
                                    Button("Tarih ekle") { step.due = min(deadline.due, .now.addingTimeInterval(3 * 86_400)) }
                                        .font(.caption.bold()).buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    .onDelete { deadline.steps.remove(atOffsets: $0) }
                    .onMove { deadline.steps.move(fromOffsets: $0, toOffset: $1) }
                    HStack {
                        TextField("Yeni adım ekle", text: $newStep).onSubmit(addStep)
                        Button(action: addStep) { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(accent) }
                            .buttonStyle(.plain).disabled(newStep.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: { Text("Adımlar") } footer: {
                    Text("İşi parçalara böl; tarihi olan adımları o sabah hatırlatırım.")
                }
                Section {
                    TextField("Not", text: $deadline.note, axis: .vertical)
                }
                if !isNew {
                    Section {
                        Button {
                            deadline.finished = .now
                            board.saveDeadline(deadline)
                            dismiss()
                        } label: { Label("Teslim ettim 🎉", systemImage: "checkmark.seal.fill").font(.headline) }
                        Button("Sil", role: .destructive) { deleting = true }
                    }
                }
            }
            .navigationTitle(isNew ? "Yeni deadline" : "Deadline").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        addStep()
                        deadline.title = deadline.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        board.saveDeadline(deadline)
                        dismiss()
                    }.disabled(deadline.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("Bu deadline silinsin mi?", isPresented: $deleting) {
                Button("Sil", role: .destructive) { board.deleteDeadline(deadline.id); dismiss() }
            }
        }
    }

    private func addStep() {
        let title = newStep.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        deadline.steps.append(Deadline.Step(title: title))
        newStep = ""
    }
}

// MARK: - Photo viewer

struct PhotoBox: Identifiable { let id = UUID(); let image: UIImage }

struct PhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    @State private var scale: CGFloat = 1
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            Image(uiImage: image).resizable().scaledToFit()
                .scaleEffect(scale)
                .gesture(MagnifyGesture().onChanged { scale = max(1, $0.magnification) }.onEnded { _ in withAnimation { scale = 1 } })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.largeTitle).symbolRenderingMode(.palette)
                    .foregroundStyle(.black, .white)
            }.padding()
        }
    }
}
