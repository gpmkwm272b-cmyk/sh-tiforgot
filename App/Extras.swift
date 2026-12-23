import SwiftUI
import UserNotifications
import UniformTypeIdentifiers
import AVFoundation
import LocalAuthentication
import AudioToolbox
import AppIntents
import EventKit
import WidgetKit
import CoreLocation
import MapKit
import HealthKit
import ActivityKit
import PhotosUI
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
    /// Real alarms (through silent mode) need iOS 26; before that a notification with sound is sent.
    static var ringsInSilent: Bool { if #available(iOS 26.0, *) { return true } else { return false } }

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
                throw NSError(domain: "Wake", code: 1, userInfo: [NSLocalizedDescriptionKey: "Alarm izni kapalı. Ayarlar > Shoot, I Forgot bölümünden alarm iznini aç."])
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
        content.body = "Shoot, I Forgot alarmı"
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw NSError(domain: "Wake", code: 2, userInfo: [NSLocalizedDescriptionKey: "Bildirim izni kapalı. Ayarlar > Shoot, I Forgot > Bildirimler bölümünden aç."])
        }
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
    /// The alarm being changed; saving replaces it.
    @State private var editing: Wake.Entry?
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
                if !Wake.ringsInSilent {
                    Section { Text("Bu iOS sürümünde alarm bildirim sesiyle gelir ve sessizde çalmaz. Sessizde de çalması için iOS 26 gerekir.").font(.footnote) }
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
                            do {
                                // The new one first: if it can't be set, the old alarm stays.
                                try await Wake.schedule(entry)
                                if let editing { Wake.cancel(editing) }
                                alarms = Wake.list(); dismiss()
                            }
                            catch { self.error = error.localizedDescription }
                        }
                    } label: {
                        Label(editing == nil ? "Alarmı kur" : "Alarmı güncelle", systemImage: "alarm.fill").font(.headline).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                    }.listRowBackground(accent)
                        .disabled(mode == 1 && hours == 0 && minutes == 0)
                    if editing != nil {
                        Button("Düzenlemeyi bırak") { editing = nil; days = [] }.font(.footnote)
                    }
                    if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                }
                if !alarms.isEmpty {
                    Section {
                        ForEach(alarms) { entry in
                            HStack {
                                Button {
                                    // Load the alarm into the form above to change it.
                                    editing = entry
                                    mode = 0
                                    time = Calendar.current.date(bySettingHour: entry.hour, minute: entry.minute, second: 0, of: .now) ?? time
                                    days = Set(entry.days)
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(String(format: "%02d.%02d", entry.hour, entry.minute)).font(.title2.bold().monospacedDigit())
                                        Text(entry.summary + (editing?.id == entry.id ? " · düzenleniyor" : "")).font(.caption).foregroundStyle(.secondary)
                                    }.foregroundStyle(.primary)
                                }.buttonStyle(.borderless)
                                Spacer()
                                Button("Sil", role: .destructive) {
                                    Wake.cancel(entry); alarms = Wake.list()
                                    if editing?.id == entry.id { editing = nil }
                                }.buttonStyle(.borderless)
                            }
                        }
                    } header: { Text("Kurulu alarmlar") } footer: { Text("Değiştirmek için alarma dokun.") }
                }
            }
            // Alarms ring by the phone's own clock, so this screen uses it too.
            .environment(\.timeZone, .current).environment(\.calendar, .current)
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
    var cycle: CycleLog? = nil
    var exit: ExitCheck? = nil
    var alarms: [Wake.Entry]? = nil
    var places: [Place]? = nil
    /// YGWB settings: program text, default rest, study times and alarm sound.
    var ygwb: [String: String]? = nil
    var study: StudyPlan? = nil

    static let ygwbKeys = ["ygwb.program", "ygwb.defaultRest", "ygwb.work", "ygwb.rest", "ygwb.sound", "ygwb.sport"]
    static func currentYGWB() -> [String: String] {
        var out: [String: String] = [:]
        for key in ygwbKeys { if let value = UserDefaults.standard.object(forKey: key) { out[key] = "\(value)" } }
        return out
    }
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
        return BackupDocument(data: try encoder.encode(BackupFile(items: try Archive.read(), calendar: try CalendarPreferences.read(), notes: try? NoteStore.read(), deadlines: DeadlineStore.read(), cycle: CycleStore.read(), exit: ExitStore.read(),
                                                                          alarms: Wake.list(), places: SavedPlaces.all(), ygwb: BackupFile.currentYGWB(), study: StudyStore.read())))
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
        if let cycle = backup.cycle, !cycle.periods.isEmpty || !(cycle.days ?? []).isEmpty {
            var current = CycleStore.read()
            let known = Set(current.periods.map { $0.start })
            current.periods += cycle.periods.filter { !known.contains($0.start) }
            current.periods.sort { $0.start < $1.start }
            // Day notes (bleeding, symptoms, notes) come back too; days already logged here win.
            let knownDays = Set((current.days ?? []).map(\.date))
            let restoredDays = (cycle.days ?? []).filter { !knownDays.contains($0.date) }
            if !restoredDays.isEmpty { current.days = ((current.days ?? []) + restoredDays).sorted { $0.date < $1.date } }
            if !current.enabled { current.enabled = cycle.enabled; current.forPartner = cycle.forPartner }
            if current.factor == nil { current.factor = cycle.factor }
            try CycleStore.write(current)
        }
        if let study = backup.study {
            var current = StudyStore.read()
            let known = Set(current.blocks.map(\.id))
            for block in study.blocks where !known.contains(block.id) { current.set(block) }
            if current.examDate == nil { current.examDate = study.examDate; current.examTitle = study.examTitle }
            try StudyStore.write(current)
        }
        if let exit = backup.exit {
            var current = ExitStore.read()
            if current.place == nil { current.place = exit.place; current.radius = exit.radius }
            current.items += exit.items.filter { !current.items.contains($0) }
            if !current.enabled { current.enabled = exit.enabled }
            if !current.timeOn && exit.timeOn { current.timeOn = true; current.hour = exit.hour; current.minute = exit.minute; current.days = exit.days }
            try ExitStore.write(current)
        }
        if let places = backup.places {
            var current = SavedPlaces.all()
            current += places.filter { p in !current.contains { $0.id == p.id || $0.name == p.name } }
            SavedPlaces.save(current)
        }
        if let ygwb = backup.ygwb {
            let defaults = UserDefaults.standard
            for (key, value) in ygwb where BackupFile.ygwbKeys.contains(key) && defaults.object(forKey: key) == nil {
                if let number = Int(value) { defaults.set(number, forKey: key) }
                else if value == "1" || value == "0" { defaults.set(value == "1", forKey: key) }
                else { defaults.set(value, forKey: key) }
            }
        }
        if let alarms = backup.alarms {
            // Alarms are set up again on the phone; ones already set are skipped.
            let known = Set(Wake.list().map(\.id))
            let missing = alarms.filter { !known.contains($0.id) && (!$0.days.isEmpty || ($0.date ?? .distantPast) > .now) }
            Task { for entry in missing { try? await Wake.schedule(entry) } }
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
                    Toggle("Gece yarısı başlasın", isOn: Binding(get: { (board.calendarPrefs.dayStart ?? 0) == 0 },
                                                               set: { midnight in board.changeCalendar { $0.dayStart = midnight ? nil : 8 * 60 } }))
                    if (board.calendarPrefs.dayStart ?? 0) != 0 {
                        DatePicker("Başlangıç saati", selection: Binding(
                            get: { TurkeyCalendar.cal.startOfDay(for: .now).addingTimeInterval(Double((board.calendarPrefs.dayStart ?? 0) * 60)) },
                            set: { date in
                                let parts = TurkeyCalendar.cal.dateComponents([.hour, .minute], from: date)
                                let minutes = (parts.hour ?? 8) * 60 + (parts.minute ?? 0)
                                board.changeCalendar { $0.dayStart = minutes == 0 ? nil : minutes }
                            }), displayedComponents: .hourAndMinute)
                    }
                    Button { Task { await board.resetCards() } } label: {
                        Label("Bildirim merkezi kartını yenile", systemImage: "arrow.clockwise")
                    }
                    if let problem = board.cardProblem { Text(problem).font(.footnote).foregroundStyle(.red) }
                } header: { Text("Rutinlerin günü") } footer: {
                    Text("Saatsiz rutinler her gün bu saatte bildirim merkezine gelir ve Yapıldı diyene kadar durur. iOS kartları ancak uygulama açıkken koymaya izin verdiği için o saatte sessiz bir “Günün rutinleri” bildirimi düşer; uygulamayı açınca hepsi tek bir “Bugün” kartında toplanır, her birinin kendi Yapıldı düğmesi olur.")
                }
                Section {
                    Button {
                        do { document = try BackupDocument.current(); exporting = true }
                        catch { note = "Yedek hazırlanamadı. " + error.localizedDescription }
                    } label: { Label("Yedek al", systemImage: "square.and.arrow.up") }
                    Button { importing = true } label: { Label("Yedeği geri yükle", systemImage: "square.and.arrow.down") }
                    Toggle("Pazar akşamı yedek hatırlat", isOn: Binding(get: { board.calendarPrefs.backupReminder != false },
                                                                       set: { on in board.changeCalendar { $0.backupReminder = on ? nil : false } }))
                } header: { Text("Yedekleme") } footer: {
                    Text("Görevlerin, rutinlerin, listelerin, deadline’ların, yıllık günlerin ve regl kayıtların tek bir dosyaya kaydedilir. Dosyayı kimseyle paylaşma. Dosyayı telefonun dışında bir yerde saklarsan uygulamayı silsen bile geri yükleyebilirsin. Geri yükleme mevcut kayıtları silmez, eksikleri ekler.")
                }
                if let note { Text(note).font(.footnote) }
                CycleSettings()
                Section {
                    Link(destination: URL(string: "https://gpmkwm272b-cmyk.github.io/shtiforgot/privacy.html")!) {
                        Label("Gizlilik politikası", systemImage: "hand.raised.fill")
                    }
                    Link(destination: URL(string: "https://gpmkwm272b-cmyk.github.io/shtiforgot/")!) {
                        Label("Destek", systemImage: "questionmark.circle")
                    }
                } header: { Text("Gizlilik ve destek") } footer: {
                    Text("Kayıtların yalnızca bu telefonda durur; hesap, sunucu ve reklam yok.")
                }
                Section {
                    Text("Siri’ye “Shoot, I Forgot görev ekle” de, sonra görevi söyle. “yarın 15.00 dişçi” gibi saatli de söyleyebilirsin.")
                        .font(.footnote)
                } header: { Text("Siri") } footer: {
                    let info = Bundle.main.infoDictionary
                    Text("Sürüm \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))")
                }
            }
            .navigationTitle("Ayarlar").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Kapat") { dismiss() } }
            .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                          defaultFilename: "ShootIForgot-yedek-" + Date.now.formatted(.iso8601.year().month().day())) { result in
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
        Board.shared.load()
        var item = Reminder()
        item.title = parsed.title.isEmpty ? text : parsed.title
        item.start = parsed.date ?? .now
        // Same rules as typing it on the home screen: "her gün", "sabitle", "önemli".
        item.important = parsed.important
        item.repeats = parsed.repeats
        item.pinned = parsed.pinned ? true : nil
        if parsed.repeats != nil {
            item.kind = .other
            item.pinned = true
            item.minutes = 30
            if parsed.date == nil {
                let cal = TurkeyCalendar.cal
                item.allDay = true
                item.start = cal.startOfDay(for: .now)
                if item.important { item.alertAt = cal.date(bySettingHour: 9, minute: 0, second: 0, of: item.start) }
            }
        }
        try Board.shared.save(item)
        await Board.shared.settle()
        if let date = parsed.date {
            return .result(dialog: "\(item.title) eklendi, \(date.formatted(.home.weekday(.wide).hour().minute())) hatırlatırım.")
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
            .alert("Bu liste silinsin mi?", isPresented: $deleting) {
                Button("Vazgeç", role: .cancel) {}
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
    var status: CLAuthorizationStatus { manager.authorizationStatus }

    func current() async -> CLLocation? {
        let status = manager.authorizationStatus
        if status == .denied || status == .restricted { return nil }
        return await withCheckedContinuation { continuation in
            waiting?.resume(returning: nil)
            waiting = continuation
            // On first use, wait for the permission answer before asking for a fix.
            if status == .notDetermined { manager.requestWhenInUseAuthorization() } else { manager.requestLocation() }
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
            else if status != .notDetermined, self.waiting != nil { self.manager.requestLocation() }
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
    @State private var renaming: Place?
    @State private var newTitle = ""

    var body: some View {
        NavigationStack {
            Form {
                if !places.isEmpty {
                    Section {
                        ForEach(places) { place in
                            Button { choose(place); dismiss() } label: {
                                Label(place.name, systemImage: icon(place.name)).foregroundStyle(.primary)
                            }
                            .contextMenu {
                                Button { renaming = place; newTitle = place.name } label: { Label("Adını değiştir", systemImage: "pencil") }
                            }
                            .swipeActions(edge: .leading) {
                                Button { renaming = place; newTitle = place.name } label: { Label("Adı", systemImage: "pencil") }.tint(accent)
                            }
                        }.onDelete { offsets in places.remove(atOffsets: offsets); SavedPlaces.save(places) }
                    } header: { Text("Kayıtlı yerler") } footer: { Text("Adını değiştirmek için sağa kaydır ya da uzun bas; silmek için sola kaydır.") }
                }
                Section {
                    TextField("Yer adı (ör. Ev, İş, Spor salonu)", text: $newName)
                    Button {
                        Task {
                            busy = true
                            defer { busy = false }
                            guard let location = await grabber.current() else {
                                note = "Konum alınamadı. Ayarlar > Shoot, I Forgot > Konum bölümünden izin ver."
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
            .alert("Yerin adı", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Ad", text: $newTitle)
                Button("Kaydet") {
                    let name = newTitle.trimmingCharacters(in: .whitespaces)
                    if let place = renaming, !name.isEmpty, let i = places.firstIndex(where: { $0.id == place.id }) {
                        places[i].name = name
                        SavedPlaces.save(places)
                    }
                    renaming = nil
                }
                Button("Vazgeç", role: .cancel) { renaming = nil }
            }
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
        TourPage(icon: "key.fill", title: "Ceplerini yokla",
                 text: "Evden çıkınca ya da seçtiğin saatte anahtar, cüzdan ve telefonunu sorarım. Listeyi sen belirlersin."),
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
        TourPage(icon: "dumbbell.fill", title: "YGWB: spor ve ders sayacı",
                 text: "Spor ya da ders sayacı. Programını yapıştır, setleri ayırırım. COOLDOWN’a basınca mola başlar, bitince alarm çalar. Kart bildirim merkezinde durur."),
        TourPage(icon: "drop.fill", title: "Regl takibi",
                 text: "Ayarlar’dan aç. Takvimde güne dokunup kanama ve belirti gir; reglini, PMS dönemini ve doğurgan günleri tahmin ederim, tekrarlayan belirtilerini öğrenirim. Apple Sağlık ile eşitlenir. Erkekler “Partnerim” seçsin, çikolata zamanını hatırlatayım 🍫"),
        TourPage(icon: "book.closed.fill", title: "Çalışma programı",
                 text: "Alttaki sekmede gün gün ya da hafta hafta ne çalışacağını yaz. “1-5 ocak farma” gibi yapıştır ya da programın fotoğrafını çek, ben ayırayım. İstersen sayfa hedefi koy (toplam ya da günlük), okudukça işaretle. Sabah o günün konusunu hatırlatırım."),
        TourPage(icon: "tray.full.fill", title: "Geçmiş",
                 text: "Yaptığın işler Geçmiş’te durur. ⋯ ile geri yükle ya da tamamen sil."),
        TourPage(icon: "calendar", title: "Takvim ve özel günler",
                 text: "Bayramlar, tatiller, doğum günlerin ve görevlerin tek takvimde. Doğum günlerini 2 gün ve 1 gün önce, pazar akşamı da haftanın özetini hatırlatırım. Bir güne basılı tutup diğer günlere sürüklersen o günlere çalışma konusu ya da görev ekleyebilirsin."),
        TourPage(icon: "pin.fill", title: "Hep gözünün önünde",
                 text: "Bir görevi bildirim merkezine sabitle. Kontrol Merkezi’ne düğme ekle ya da Siri’ye “Shoot, I Forgot görev ekle” de."),
        TourPage(icon: "externaldrive.fill", title: "Kayıtların sende",
                 text: "Her şey sadece bu telefonda durur. Ayarlar’dan yedek alabilirsin.")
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
                            BrandLogo().frame(maxWidth: 280)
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
                // While open, taps on the row only close it; the catcher moves with the row so the
                // revealed Düzenle/Sil buttons stay tappable.
                .allowsHitTesting(offset == 0)
                .overlay { if offset != 0 { Color.white.opacity(0.001).contentShape(Rectangle()).onTapGesture { close() } } }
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
        let grabber = LocationGrabber()   // keep the delegate alive until the fix arrives
        if let location = await grabber.current() {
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
                            if remind { board.askForAlerts() }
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
        // A study plan for the "study" screenshot.
        var study = StudyPlan()
        let week = StudyPlan.weekStart(now)
        func wd(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: week)! }
        study.set(StudyBlock(start: wd(0), end: wd(4), topic: "Farmakoloji: Antibiyotikler",
                             items: [.init(title: "Beta-laktamlar", done: true), .init(title: "Makrolidler", done: true), .init(title: "Kinolonlar")]))
        study.set(StudyBlock(start: wd(5), end: wd(5), topic: "Haftalık tekrar"))
        study.set(StudyBlock(start: wd(7), end: wd(11), topic: "Mikrobiyoloji"))
        study.set(StudyBlock(start: wd(14), end: wd(20), topic: "Patoloji"))
        study.examTitle = "TUS"; study.examDate = cal.date(byAdding: .day, value: 87, to: today)
        try? StudyStore.write(study)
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
                if editing == nil { board.message = "Bu deadline silinmiş." }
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
            .alert("Bu deadline silinsin mi?", isPresented: $deleting) {
                Button("Vazgeç", role: .cancel) {}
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

// The games are left out of the app for now: nothing opens them, and unused features must not ship
// (App Review 2.3.1). Add GAMES to SWIFT_ACTIVE_COMPILATION_CONDITIONS to bring them back.
#if GAMES
// MARK: - Memory games

enum GameScores {
    static func best(_ key: String) -> Int { UserDefaults.standard.integer(forKey: "best." + key) }
    @discardableResult static func record(_ key: String, _ value: Int, lowerIsBetter: Bool = false) -> Bool {
        let old = best(key)
        let better = old == 0 || (lowerIsBetter ? value < old : value > old)
        if better { UserDefaults.standard.set(value, forKey: "best." + key) }
        return better
    }
}

struct GamesHub: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { SequenceGame() } label: {
                        row("square.grid.2x2.fill", "Sırayı hatırla", "Yanan kutuları aynı sırayla bas.", "Rekor: \(GameScores.best("sequence")) adım")
                    }
                    NavigationLink { PairsGame() } label: {
                        row("rectangle.on.rectangle.angled", "Eşini bul", "Kartları çevir, eşleri bul.", GameScores.best("pairs") == 0 ? "Henüz rekor yok" : "Rekor: \(GameScores.best("pairs")) hamle")
                    }
                    NavigationLink { VaultRunGame() } label: {
                        row("figure.run", "Kasa Koşusu", "Kelimeleri ezberle, engelleri aş, kasayı aç.", "Rekor: \(GameScores.best("vault")). bölüm")
                    }
                    NavigationLink { TriviaGame() } label: {
                        row("questionmark.bubble.fill", "Bilgi yarışması", "Genel kültür, tarihler ve senin özel günlerin.", "Rekor: \(GameScores.best("trivia"))/10")
                    }
                } footer: { Text("Kısa bir mola, biraz da hafıza egzersizi.") }
            }
            .navigationTitle("Hafıza oyunları")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } } }
        }
    }

    private func row(_ icon: String, _ title: String, _ text: String, _ score: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(.black)
                .frame(width: 46, height: 46).background(accent, in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.caption).foregroundStyle(.secondary)
                Text(score).font(.caption2.bold()).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }
}

// 1. Sequence (Simon-style)

struct SequenceGame: View {
    private let tiles = 9
    @State private var sequence: [Int] = []
    @State private var input: [Int] = []
    @State private var lit: Int?
    @State private var showing = false
    @State private var over = false
    @State private var started = false
    @State private var newRecord = false

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 4) {
                Text(started ? "\(max(0, sequence.count - (over ? 1 : 0))) adım" : "Hazır mısın?").font(.largeTitle.bold()).monospacedDigit()
                Text(over ? (newRecord ? "Yeni rekor! 🎉" : "Rekor: \(GameScores.best("sequence")) adım")
                     : (showing ? "İzle…" : (started ? "Sıra sende" : "Kutular sırayla yanacak, aynı sırayla bas.")))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(0..<tiles, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 18)
                        .fill(lit == i ? accent : Color(.secondarySystemGroupedBackground))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color(.separator), lineWidth: 0.5))
                        .aspectRatio(1, contentMode: .fit)
                        .scaleEffect(lit == i ? 0.94 : 1)
                        .animation(.easeOut(duration: 0.15), value: lit)
                        .onTapGesture { tap(i) }
                }
            }.padding(.horizontal, 24).disabled(showing || over || !started)
            if !started || over {
                Button { start() } label: {
                    Text(over ? "Tekrar oyna" : "Başla").font(.headline).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(.vertical, 14).background(accent, in: RoundedRectangle(cornerRadius: 16))
                }.padding(.horizontal, 24)
            }
            Spacer()
        }
        .padding(.top, 24)
        .navigationTitle("Sırayı hatırla").navigationBarTitleDisplayMode(.inline)
    }

    private func start() {
        sequence = []; over = false; started = true; newRecord = false
        next()
    }

    private func next() {
        input = []
        sequence.append(Int.random(in: 0..<tiles))
        Task { @MainActor in
            showing = true
            try? await Task.sleep(for: .milliseconds(500))
            let speed = max(250, 650 - sequence.count * 25)
            for i in sequence {
                lit = i
                try? await Task.sleep(for: .milliseconds(speed))
                lit = nil
                try? await Task.sleep(for: .milliseconds(150))
            }
            showing = false
        }
    }

    private func tap(_ i: Int) {
        lit = i
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(180)); if lit == i { lit = nil } }
        input.append(i)
        guard sequence[input.count - 1] == i else {
            over = true
            newRecord = GameScores.record("sequence", sequence.count - 1)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        if input.count == sequence.count {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(450)); next() }
        }
    }
}

// 2. Pairs

struct PairsGame: View {
    private struct Card: Identifiable { let id = UUID(); let symbol: String; var up = false; var matched = false }
    private static let symbols = ["key.fill", "pills.fill", "car.fill", "alarm.fill", "gift.fill", "cart.fill", "bell.fill", "hourglass"]
    @State private var cards: [Card] = []
    @State private var moves = 0
    @State private var busy = false
    @State private var newRecord = false

    private var won: Bool { !cards.isEmpty && cards.allSatisfy(\.matched) }

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Label("\(moves) hamle", systemImage: "hand.tap.fill")
                Spacer()
                let best = GameScores.best("pairs")
                Text(best == 0 ? "Rekor yok" : "Rekor: \(best)")
            }.font(.headline.monospacedDigit()).padding(.horizontal, 24)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(cards.indices, id: \.self) { i in
                    let card = cards[i]
                    ZStack {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(card.up || card.matched ? Color(.secondarySystemGroupedBackground) : accent)
                        if card.up || card.matched {
                            Image(systemName: card.symbol).font(.title).foregroundStyle(card.matched ? .secondary : .primary)
                        } else {
                            Text("?").font(.title.bold()).foregroundStyle(.black.opacity(0.5))
                        }
                    }
                    .aspectRatio(0.8, contentMode: .fit)
                    .rotation3DEffect(.degrees(card.up || card.matched ? 0 : 180), axis: (x: 0, y: 1, z: 0))
                    .animation(.easeInOut(duration: 0.25), value: card.up)
                    .onTapGesture { flip(i) }
                }
            }.padding(.horizontal, 20)
            if won {
                VStack(spacing: 8) {
                    Text(newRecord ? "Yeni rekor! 🎉" : "Bitti! 👏").font(.title2.bold())
                    Button { deal() } label: {
                        Text("Tekrar oyna").font(.headline).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).padding(.vertical, 14).background(accent, in: RoundedRectangle(cornerRadius: 16))
                    }.padding(.horizontal, 24)
                }
            }
            Spacer()
        }
        .padding(.top, 20)
        .navigationTitle("Eşini bul").navigationBarTitleDisplayMode(.inline)
        .onAppear { if cards.isEmpty { deal() } }
    }

    private func deal() {
        cards = (Self.symbols + Self.symbols).shuffled().map { Card(symbol: $0) }
        moves = 0; newRecord = false
    }

    private func flip(_ i: Int) {
        guard !busy, !cards[i].up, !cards[i].matched else { return }
        cards[i].up = true
        let open = cards.indices.filter { cards[$0].up && !cards[$0].matched }
        guard open.count == 2 else { return }
        moves += 1
        if cards[open[0]].symbol == cards[open[1]].symbol {
            cards[open[0]].matched = true; cards[open[1]].matched = true
            cards[open[0]].up = false; cards[open[1]].up = false
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if won { newRecord = GameScores.record("pairs", moves, lowerIsBetter: true) }
        } else {
            busy = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(800))
                cards[open[0]].up = false; cards[open[1]].up = false
                busy = false
            }
        }
    }
}

// 3. Trivia

struct TriviaQuestion: Identifiable {
    let id = UUID()
    let text: String
    let options: [String]
    let answer: String
    var personal = false
}

enum TriviaBank {
    static let general: [(String, String, [String])] = [
        ("Türkiye Cumhuriyeti hangi yıl ilan edildi?", "1923", ["1920", "1919", "1924"]),
        ("İstanbul hangi yıl fethedildi?", "1453", ["1461", "1402", "1517"]),
        ("Malazgirt Meydan Muharebesi hangi yıl yapıldı?", "1071", ["1176", "1038", "1243"]),
        ("TBMM hangi yıl açıldı?", "1920", ["1923", "1919", "1921"]),
        ("Çanakkale Deniz Zaferi hangi yıl kazanıldı?", "1915", ["1918", "1912", "1922"]),
        ("Harf İnkılabı hangi yıl yapıldı?", "1928", ["1925", "1934", "1923"]),
        ("Türk kadınına milletvekili seçme ve seçilme hakkı hangi yıl verildi?", "1934", ["1930", "1923", "1946"]),
        ("Atatürk hangi şehirde doğdu?", "Selanik", ["İstanbul", "Manastır", "Edirne"]),
        ("Türkiye'nin en yüksek dağı hangisidir?", "Ağrı Dağı", ["Erciyes", "Uludağ", "Kaçkar Dağı"]),
        ("Türkiye sınırları içinde doğup denize dökülen en uzun nehir hangisidir?", "Kızılırmak", ["Sakarya", "Yeşilırmak", "Fırat"]),
        ("Nobel Edebiyat Ödülü'nü kazanan Türk yazar kimdir?", "Orhan Pamuk", ["Yaşar Kemal", "Nazım Hikmet", "Elif Şafak"]),
        ("Fransız İhtilali hangi yıl başladı?", "1789", ["1776", "1815", "1848"]),
        ("Birinci Dünya Savaşı hangi yıl başladı?", "1914", ["1912", "1918", "1939"]),
        ("İkinci Dünya Savaşı hangi yıl sona erdi?", "1945", ["1944", "1939", "1950"]),
        ("Berlin Duvarı hangi yıl yıkıldı?", "1989", ["1991", "1985", "1961"]),
        ("İnsan Ay'a ilk kez hangi yıl ayak bastı?", "1969", ["1961", "1972", "1957"]),
        ("Ay'a ilk ayak basan insan kimdir?", "Neil Armstrong", ["Yuri Gagarin", "Buzz Aldrin", "Michael Collins"]),
        ("Güneş'e en yakın gezegen hangisidir?", "Merkür", ["Venüs", "Mars", "Dünya"]),
        ("Güneş Sistemi'nde kaç gezegen vardır?", "8", ["9", "7", "10"]),
        ("Dünyanın en büyük okyanusu hangisidir?", "Pasifik", ["Atlas", "Hint", "Arktik"]),
        ("Yüzölçümü en büyük kıta hangisidir?", "Asya", ["Afrika", "Kuzey Amerika", "Avrupa"]),
        ("Suyun kimyasal formülü nedir?", "H₂O", ["CO₂", "H₂O₂", "O₂"]),
        ("En küçük asal sayı kaçtır?", "2", ["1", "3", "0"]),
        ("Penisilini kim keşfetti?", "Alexander Fleming", ["Louis Pasteur", "Robert Koch", "Marie Curie"]),
        ("DNA'nın çift sarmal yapısını kimler tanımladı?", "Watson ve Crick", ["Mendel ve Darwin", "Pasteur ve Koch", "Curie çifti"]),
        ("İnsan vücudundaki en büyük organ hangisidir?", "Deri", ["Karaciğer", "Akciğer", "Beyin"]),
        ("Sağlıklı bir insan hücresinde kaç kromozom bulunur?", "46", ["44", "48", "23"]),
        ("İnsan kalbinde kaç oda vardır?", "4", ["2", "3", "6"]),
        ("Retinol hangi vitaminin bir formudur?", "A vitamini", ["C vitamini", "D vitamini", "E vitamini"]),
        ("Mona Lisa tablosunu kim yaptı?", "Leonardo da Vinci", ["Michelangelo", "Rafael", "Rembrandt"]),
        ("Telefonun mucidi olarak bilinen kişi kimdir?", "Alexander Graham Bell", ["Thomas Edison", "Nikola Tesla", "Samuel Morse"]),
        ("Rönesans hangi ülkede başladı?", "İtalya", ["Fransa", "İngiltere", "Almanya"]),
        ("Antik Olimpiyat Oyunları hangi ülkede doğdu?", "Yunanistan", ["İtalya", "Mısır", "Türkiye"]),
        ("Işığın boşluktaki hızı yaklaşık kaçtır?", "300.000 km/sn", ["30.000 km/sn", "3.000.000 km/sn", "150.000 km/sn"]),
        ("Türkiye'nin başkenti hangi yıl Ankara oldu?", "1923", ["1920", "1924", "1938"]),
    ]

    static func round(annual: [AnnualDay]) -> [TriviaQuestion] {
        var result: [TriviaQuestion] = []
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "tr_TR")
        formatter.dateFormat = "d MMMM"
        let cal = TurkeyCalendar.cal
        func dayText(_ date: Date) -> String { formatter.string(from: date) }
        func randomDays(excluding: String, count: Int) -> [String] {
            var set: Set<String> = []
            while set.count < count {
                let d = cal.date(from: DateComponents(year: 2024, month: Int.random(in: 1...12), day: Int.random(in: 1...28)))!
                let t = dayText(d)
                if t != excluding { set.insert(t) }
            }
            return Array(set)
        }
        // Personal yearly days.
        for day in annual.shuffled().prefix(4) where !day.name.isEmpty {
            let correct = dayText(day.date)
            let others = annual.filter { $0.id != day.id }.map { dayText($0.date) }.filter { $0 != correct }
            let wrong = Array((Array(Set(others)).shuffled() + randomDays(excluding: correct, count: 3)).prefix(3))
            let kind = day.kind.lowercased(with: Locale(identifier: "tr_TR"))
            result.append(TriviaQuestion(text: "\(day.name) – \(kind) ne zaman?", options: (wrong + [correct]).shuffled(), answer: correct, personal: true))
        }
        if annual.count >= 2, let day = annual.randomElement() {
            let wrong = annual.filter { $0.id != day.id }.map(\.name).shuffled().prefix(3)
            result.append(TriviaQuestion(text: "\(dayText(day.date)) kimin \(day.kind.lowercased(with: Locale(identifier: "tr_TR")))?",
                                         options: (Array(wrong) + [day.name]).shuffled(), answer: day.name, personal: true))
        }
        // Public days with fixed dates.
        for (month, d, title) in TurkeyCalendar.holidays.shuffled().prefix(2) where title != "Cumhuriyet Bayramı başlangıcı" {
            let date = cal.date(from: DateComponents(year: 2024, month: month, day: d))!
            let correct = dayText(date)
            result.append(TriviaQuestion(text: "\(title) hangi gün?", options: (randomDays(excluding: correct, count: 3) + [correct]).shuffled(), answer: correct))
        }
        let generalCount = max(0, 10 - result.count)
        result += freshGeneral(generalCount).map { TriviaQuestion(text: $0.0, options: ([$0.1] + $0.2).shuffled(), answer: $0.1) }
        return Array(result.shuffled().prefix(10))
    }
}

struct TriviaGame: View {
    @EnvironmentObject private var board: Board
    @State private var questions: [TriviaQuestion] = []
    @State private var index = 0
    @State private var score = 0
    @State private var picked: String?
    @State private var newRecord = false

    var body: some View {
        VStack(spacing: 20) {
            if questions.isEmpty {
                ProgressView()
            } else if index < questions.count {
                let q = questions[index]
                HStack {
                    Text("Soru \(index + 1)/\(questions.count)").font(.subheadline.bold()).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(score) doğru").font(.subheadline.bold().monospacedDigit())
                }
                ProgressView(value: Double(index), total: Double(questions.count)).tint(accent)
                if q.personal {
                    Label("Senin özel günlerin", systemImage: "gift.fill").font(.caption.bold()).foregroundStyle(.black)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(accent, in: Capsule())
                }
                Text(q.text).font(.title3.bold()).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                VStack(spacing: 10) {
                    ForEach(q.options, id: \.self) { option in
                        Button { choose(option, q) } label: {
                            HStack {
                                Text(option).font(.headline)
                                Spacer()
                                if picked != nil && option == q.answer { Image(systemName: "checkmark.circle.fill") }
                                else if picked == option { Image(systemName: "xmark.circle.fill") }
                            }
                            .foregroundStyle(.primary)
                            .padding(16).frame(maxWidth: .infinity)
                            .background(color(option, q), in: RoundedRectangle(cornerRadius: 14))
                        }.buttonStyle(.plain).disabled(picked != nil)
                    }
                }
                if picked != nil {
                    Button { advance() } label: {
                        Text(index == questions.count - 1 ? "Sonucu gör" : "Sonraki soru").font(.headline).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).padding(.vertical, 14).background(accent, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            } else {
                Spacer()
                Text("\(score)/\(questions.count)").font(.system(size: 64, weight: .black, design: .rounded))
                Text(newRecord ? "Yeni rekor! 🎉" : (score >= 8 ? "Hafızan sağlam 💪" : score >= 5 ? "Fena değil!" : "Biraz daha pratik 😅"))
                    .font(.title3.bold())
                if board.calendarPrefs.annual.isEmpty {
                    Text("Takvime doğum günlerini eklersen onları da sorarım.").font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button { start() } label: {
                    Text("Yeni tur").font(.headline).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(.vertical, 14).background(accent, in: RoundedRectangle(cornerRadius: 16))
                }
                Spacer()
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .navigationTitle("Bilgi yarışması").navigationBarTitleDisplayMode(.inline)
        .onAppear { if questions.isEmpty { start() } }
    }

    private func color(_ option: String, _ q: TriviaQuestion) -> Color {
        guard let picked else { return Color(.secondarySystemGroupedBackground) }
        if option == q.answer { return Color.green.opacity(0.25) }
        if option == picked { return Color.red.opacity(0.25) }
        return Color(.secondarySystemGroupedBackground)
    }

    private func start() {
        questions = TriviaBank.round(annual: board.calendarPrefs.annual)
        index = 0; score = 0; picked = nil; newRecord = false
    }

    private func choose(_ option: String, _ q: TriviaQuestion) {
        picked = option
        if option == q.answer { score += 1; UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        else { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    }

    private func advance() {
        picked = nil
        index += 1
        if index == questions.count { newRecord = GameScores.record("trivia", score) }
    }
}

extension TriviaBank {
    static let world: [(String, String, [String])] = [
        // Coğrafya
        ("Avustralya'nın başkenti neresidir?", "Kanberra", ["Sidney", "Melbourne", "Perth"]),
        ("Kanada'nın başkenti neresidir?", "Ottawa", ["Toronto", "Montreal", "Vancouver"]),
        ("Brezilya'nın başkenti neresidir?", "Brasília", ["Rio de Janeiro", "São Paulo", "Salvador"]),
        ("Japonya'nın başkenti neresidir?", "Tokyo", ["Osaka", "Kyoto", "Hiroşima"]),
        ("İzlanda'nın başkenti neresidir?", "Reykjavik", ["Oslo", "Helsinki", "Kopenhag"]),
        ("Mısır'ın başkenti neresidir?", "Kahire", ["İskenderiye", "Luksor", "Giza"]),
        ("Arjantin'in başkenti neresidir?", "Buenos Aires", ["Santiago", "Montevideo", "Lima"]),
        ("Güney Kore'nin başkenti neresidir?", "Seul", ["Busan", "Pyongyang", "Tokyo"]),
        ("Dünyanın en yüksek dağı hangisidir?", "Everest", ["K2", "Kilimanjaro", "Mont Blanc"]),
        ("Dünyanın en büyük sıcak çölü hangisidir?", "Sahra", ["Gobi", "Kalahari", "Atacama"]),
        ("Yüzölçümü en büyük ülke hangisidir?", "Rusya", ["Kanada", "Çin", "ABD"]),
        ("Dünyanın yüzölçümü en küçük ülkesi hangisidir?", "Vatikan", ["Monako", "San Marino", "Lihtenştayn"]),
        ("Okyanusların en derin noktası hangisidir?", "Mariana Çukuru", ["Porto Riko Çukuru", "Japon Çukuru", "Tonga Çukuru"]),
        ("Machu Picchu hangi ülkededir?", "Peru", ["Meksika", "Şili", "Bolivya"]),
        ("Tac Mahal hangi ülkededir?", "Hindistan", ["Pakistan", "İran", "Bangladeş"]),
        ("Sagrada Familia hangi şehirdedir?", "Barselona", ["Madrid", "Lizbon", "Sevilla"]),
        ("Kolezyum hangi şehirdedir?", "Roma", ["Atina", "Napoli", "Milano"]),
        ("Özgürlük Heykeli hangi şehirdedir?", "New York", ["Washington", "Boston", "Paris"]),
        ("Bayrağında akçaağaç yaprağı olan ülke hangisidir?", "Kanada", ["İsviçre", "Avusturya", "Japonya"]),
        ("Amazon yağmur ormanlarının büyük kısmı hangi ülkededir?", "Brezilya", ["Peru", "Kolombiya", "Venezuela"]),
        ("Kilimanjaro Dağı hangi kıtadadır?", "Afrika", ["Asya", "Güney Amerika", "Avrupa"]),
        ("Grönland hangi ülkeye bağlıdır?", "Danimarka", ["Norveç", "Kanada", "İzlanda"]),
        ("Alplerin en yüksek dağı hangisidir?", "Mont Blanc", ["Matterhorn", "Eiger", "Zugspitze"]),
        ("“Yükselen Güneş Ülkesi” olarak bilinen ülke hangisidir?", "Japonya", ["Çin", "Kore", "Tayland"]),
        ("Giza piramitleri hangi ülkededir?", "Mısır", ["Meksika", "Sudan", "Irak"]),
        ("Dünyada kaç kıta olduğu kabul edilir (yaygın model)?", "7", ["5", "6", "8"]),
        // Tarih
        ("Kristof Kolomb Amerika kıtasına hangi yıl ulaştı?", "1492", ["1453", "1519", "1607"]),
        ("Magna Carta hangi yıl imzalandı?", "1215", ["1066", "1492", "1648"]),
        ("ABD Bağımsızlık Bildirgesi hangi yıl ilan edildi?", "1776", ["1789", "1812", "1865"]),
        ("Roma İmparatorluğu'nun ilk imparatoru kimdir?", "Augustus", ["Jül Sezar", "Neron", "Konstantin"]),
        ("Büyük İskender hangi krallığın hükümdarıydı?", "Makedonya", ["Sparta", "Pers", "Roma"]),
        ("Titanik hangi yıl battı?", "1912", ["1905", "1915", "1921"]),
        ("Sovyetler Birliği hangi yıl dağıldı?", "1991", ["1989", "1985", "1993"]),
        ("Napolyon son ve kesin yenilgisini hangi savaşta aldı?", "Waterloo", ["Austerlitz", "Leipzig", "Borodino"]),
        ("Avrupa'da hareketli harflerle matbaayı geliştiren kişi kimdir?", "Johannes Gutenberg", ["Martin Luther", "Galileo Galilei", "Leonardo da Vinci"]),
        ("İlk modern Olimpiyat Oyunları (1896) hangi şehirde yapıldı?", "Atina", ["Paris", "Londra", "Roma"]),
        ("Osmanlı Devleti'nin kurucusu kimdir?", "Osman Bey", ["Orhan Bey", "Ertuğrul Gazi", "I. Murad"]),
        ("Kanuni Sultan Süleyman'ın babası kimdir?", "Yavuz Sultan Selim", ["II. Bayezid", "Fatih Sultan Mehmet", "II. Selim"]),
        ("Lozan Antlaşması hangi yıl imzalandı?", "1923", ["1920", "1922", "1926"]),
        ("Sakarya Meydan Muharebesi hangi yıl yapıldı?", "1921", ["1919", "1920", "1922"]),
        ("Martin Luther King “I Have a Dream” konuşmasını hangi yıl yaptı?", "1963", ["1955", "1968", "1971"]),
        ("Nelson Mandela hangi ülkenin devlet başkanı oldu?", "Güney Afrika", ["Kenya", "Nijerya", "Zimbabve"]),
        // Bilim
        ("Altının kimyasal sembolü nedir?", "Au", ["Ag", "Al", "Gd"]),
        ("Demirin kimyasal sembolü nedir?", "Fe", ["Ir", "De", "F"]),
        ("Periyodik tablonun ilk elementi hangisidir?", "Hidrojen", ["Helyum", "Lityum", "Oksijen"]),
        ("Havada en çok bulunan gaz hangisidir?", "Azot", ["Oksijen", "Karbondioksit", "Argon"]),
        ("Bitkiler fotosentez için havadan hangi gazı alır?", "Karbondioksit", ["Oksijen", "Azot", "Hidrojen"]),
        ("Evrensel çekim yasasını kim ortaya koydu?", "Isaac Newton", ["Galileo Galilei", "Albert Einstein", "Johannes Kepler"]),
        ("Görelilik kuramını kim geliştirdi?", "Albert Einstein", ["Niels Bohr", "Max Planck", "Isaac Newton"]),
        ("Su, deniz seviyesinde kaç derecede kaynar?", "100 °C", ["90 °C", "80 °C", "120 °C"]),
        ("Güneş Sistemi'nin en büyük gezegeni hangisidir?", "Jüpiter", ["Satürn", "Neptün", "Uranüs"]),
        ("“Kızıl Gezegen” olarak bilinen gezegen hangisidir?", "Mars", ["Venüs", "Jüpiter", "Merkür"]),
        ("Belirgin halkalarıyla ünlü gezegen hangisidir?", "Satürn", ["Mars", "Merkür", "Venüs"]),
        ("Işık yılı neyin ölçü birimidir?", "Uzaklık", ["Zaman", "Hız", "Parlaklık"]),
        ("Ses hangi ortamda yayılamaz?", "Boşlukta", ["Suda", "Havada", "Demirde"]),
        ("Elmas hangi elementten oluşur?", "Karbon", ["Silisyum", "Kalsiyum", "Kükürt"]),
        ("Pi sayısının yaklaşık değeri nedir?", "3,14", ["2,71", "1,61", "3,41"]),
        ("Evrim kuramıyla tanınan bilim insanı kimdir?", "Charles Darwin", ["Gregor Mendel", "Louis Pasteur", "Carl Linnaeus"]),
        ("İki farklı bilim dalında Nobel kazanan ilk kişi kimdir?", "Marie Curie", ["Albert Einstein", "Linus Pauling", "Niels Bohr"]),
        ("Çiçek hastalığına karşı ilk aşıyı geliştiren kimdir?", "Edward Jenner", ["Louis Pasteur", "Robert Koch", "Jonas Salk"]),
        // İnsan vücudu ve sağlık
        ("Yetişkin bir insanda kaç kemik bulunur?", "206", ["186", "212", "256"]),
        ("İnsülin hangi organdan salgılanır?", "Pankreas", ["Karaciğer", "Böbrek", "Dalak"]),
        ("Kana kırmızı rengini veren protein hangisidir?", "Hemoglobin", ["Melanin", "Kolajen", "Keratin"]),
        ("Deri, saç ve göz rengini belirleyen pigment hangisidir?", "Melanin", ["Karoten", "Hemoglobin", "Bilirubin"]),
        ("Cilt kanseri riskini en çok artıran güneş ışını hangisidir?", "Ultraviyole (UV)", ["Kızılötesi", "Görünür ışık", "Mikrodalga"]),
        ("Deride güneş ışığıyla üretilen vitamin hangisidir?", "D vitamini", ["C vitamini", "B12 vitamini", "K vitamini"]),
        ("C vitamini eksikliğinin yol açtığı hastalık hangisidir?", "Skorbüt", ["Raşitizm", "Beriberi", "Pellagra"]),
        ("Bir çocukta kaç süt dişi bulunur?", "20", ["24", "16", "32"]),
        ("Antibiyotikler hangi mikroplara karşı etkilidir?", "Bakteriler", ["Virüsler", "Prionlar", "Hepsi"]),
        ("Saçı ve tırnağı oluşturan temel protein hangisidir?", "Keratin", ["Kolajen", "Elastin", "Albümin"]),
        // Sanat ve edebiyat
        ("“Suç ve Ceza” romanının yazarı kimdir?", "Dostoyevski", ["Tolstoy", "Çehov", "Gogol"]),
        ("“Savaş ve Barış” romanının yazarı kimdir?", "Tolstoy", ["Dostoyevski", "Puşkin", "Turgenyev"]),
        ("“Don Kişot” romanının yazarı kimdir?", "Cervantes", ["Dante", "Boccaccio", "Lope de Vega"]),
        ("“Hamlet” oyununun yazarı kimdir?", "Shakespeare", ["Molière", "Goethe", "Marlowe"]),
        ("“Sefiller” romanının yazarı kimdir?", "Victor Hugo", ["Balzac", "Flaubert", "Zola"]),
        ("“1984” romanının yazarı kimdir?", "George Orwell", ["Aldous Huxley", "Ray Bradbury", "H. G. Wells"]),
        ("“Yüzüklerin Efendisi”nin yazarı kimdir?", "J. R. R. Tolkien", ["C. S. Lewis", "George R. R. Martin", "J. K. Rowling"]),
        ("“Küçük Prens”in yazarı kimdir?", "Antoine de Saint-Exupéry", ["Jules Verne", "Albert Camus", "Victor Hugo"]),
        ("“Simyacı” romanının yazarı kimdir?", "Paulo Coelho", ["Gabriel García Márquez", "Isabel Allende", "Jorge Amado"]),
        ("“Yıldızlı Gece” tablosu hangi ressamındır?", "Vincent van Gogh", ["Claude Monet", "Paul Cézanne", "Edgar Degas"]),
        ("“Guernica” tablosu hangi ressamındır?", "Pablo Picasso", ["Salvador Dalí", "Joan Miró", "Henri Matisse"]),
        ("“Çığlık” tablosu hangi ressamındır?", "Edvard Munch", ["Gustav Klimt", "Egon Schiele", "Van Gogh"]),
        ("Sistina Şapeli'nin tavan fresklerini kim yaptı?", "Michelangelo", ["Rafael", "Donatello", "Botticelli"]),
        ("“İnce Memed” romanının yazarı kimdir?", "Yaşar Kemal", ["Orhan Kemal", "Kemal Tahir", "Fakir Baykurt"]),
        ("“Kürk Mantolu Madonna” romanının yazarı kimdir?", "Sabahattin Ali", ["Sait Faik", "Ahmet Hamdi Tanpınar", "Peyami Safa"]),
        ("“Tutunamayanlar” romanının yazarı kimdir?", "Oğuz Atay", ["Yusuf Atılgan", "Bilge Karasu", "Orhan Pamuk"]),
        ("“Saatleri Ayarlama Enstitüsü”nün yazarı kimdir?", "Ahmet Hamdi Tanpınar", ["Halit Ziya", "Reşat Nuri", "Yakup Kadri"]),
        ("İstiklal Marşı'nın şairi kimdir?", "Mehmet Akif Ersoy", ["Namık Kemal", "Tevfik Fikret", "Ziya Gökalp"]),
        // Müzik
        ("“Ay Işığı Sonatı”nın bestecisi kimdir?", "Beethoven", ["Mozart", "Chopin", "Bach"]),
        ("“Dört Mevsim”in bestecisi kimdir?", "Vivaldi", ["Händel", "Haydn", "Bach"]),
        ("“Sihirli Flüt” operasının bestecisi kimdir?", "Mozart", ["Verdi", "Wagner", "Puccini"]),
        ("The Beatles hangi şehirde kuruldu?", "Liverpool", ["Londra", "Manchester", "Dublin"]),
        ("Standart bir piyanoda kaç tuş vardır?", "88", ["76", "96", "64"]),
        ("“Yunus Emre” oratoryosunun bestecisi kimdir?", "Ahmet Adnan Saygun", ["Cemal Reşit Rey", "Ulvi Cemal Erkin", "Hasan Ferit Alnar"]),
        // Spor
        ("Futbolda bir takım sahada kaç oyuncuyla oynar?", "11", ["10", "9", "12"]),
        ("Basketbolda bir takım sahada kaç oyuncuyla oynar?", "5", ["6", "7", "4"]),
        ("Voleybolda bir takım sahada kaç oyuncuyla oynar?", "6", ["5", "7", "8"]),
        ("FIFA Dünya Kupası kaç yılda bir düzenlenir?", "4", ["2", "3", "5"]),
        ("Olimpiyat bayrağında kaç halka vardır?", "5", ["4", "6", "7"]),
        ("Maraton koşusu kaç kilometredir?", "42,195 km", ["40 km", "21,1 km", "50 km"]),
        ("Wimbledon tenis turnuvası hangi ülkede yapılır?", "İngiltere", ["Fransa", "ABD", "Avustralya"]),
        ("Satranç tahtasında kaç kare vardır?", "64", ["49", "81", "100"]),
        ("Tour de France hangi spor dalında yapılır?", "Bisiklet", ["Atletizm", "Yelken", "Otomobil"]),
        // Buluşlar ve teknoloji
        ("İlk motorlu uçağı uçuran kardeşler kimlerdir?", "Wright kardeşler", ["Lumière kardeşler", "Grimm kardeşler", "Montgolfier kardeşler"]),
        ("World Wide Web'i (internet sitelerini) kim icat etti?", "Tim Berners-Lee", ["Bill Gates", "Steve Jobs", "Alan Turing"]),
        ("Dinamiti kim icat etti?", "Alfred Nobel", ["Thomas Edison", "Nikola Tesla", "James Watt"]),
        ("Microsoft'un kurucularından biri kimdir?", "Bill Gates", ["Steve Jobs", "Larry Page", "Jeff Bezos"]),
        ("Apple'ın kurucularından biri kimdir?", "Steve Jobs", ["Bill Gates", "Mark Zuckerberg", "Elon Musk"]),
        ("Ampulün yaygınlaşmasını sağlayan mucit kimdir?", "Thomas Edison", ["Nikola Tesla", "Benjamin Franklin", "Michael Faraday"]),
        // Doğa ve hayvanlar
        ("En hızlı kara hayvanı hangisidir?", "Çita", ["Aslan", "Antilop", "At"]),
        ("Dünyanın en büyük memelisi hangisidir?", "Mavi balina", ["Fil", "Kambur balina", "Zürafa"]),
        ("Dev pandanın ana besini nedir?", "Bambu", ["Okaliptüs", "Balık", "Meyve"]),
        ("“Çölün gemisi” olarak bilinen hayvan hangisidir?", "Deve", ["At", "Lama", "Eşek"]),
        ("Gökkuşağında kaç renk sayılır?", "7", ["5", "6", "8"]),
        ("Kahvenin anavatanı olarak kabul edilen ülke hangisidir?", "Etiyopya", ["Brezilya", "Kolombiya", "Yemen"]),
        // Kültür ve günlük hayat
        ("Japonya'nın para birimi nedir?", "Yen", ["Yuan", "Won", "Ringgit"]),
        ("İngiltere'nin para birimi nedir?", "Sterlin", ["Euro", "Dolar", "Frank"]),
        ("İsviçre'nin para birimi nedir?", "İsviçre frangı", ["Euro", "Kron", "Sterlin"]),
        ("Ana dili olarak en çok konuşulan dil hangisidir?", "Çince (Mandarin)", ["İngilizce", "İspanyolca", "Hintçe"]),
        ("Bir haftada kaç saat vardır?", "168", ["144", "160", "172"]),
        ("Paella hangi ülkenin yemeğidir?", "İspanya", ["İtalya", "Portekiz", "Meksika"]),
        ("Suşi hangi ülkenin mutfağına aittir?", "Japonya", ["Çin", "Kore", "Tayland"]),
        ("Pizza hangi ülkenin mutfağından dünyaya yayıldı?", "İtalya", ["Yunanistan", "Fransa", "ABD"]),
    ]

    /// Picks general questions the player hasn't seen yet; starts over once the pool is used up.
    static func freshGeneral(_ count: Int) -> [(String, String, [String])] {
        let pool = general + world
        var seen = Set(UserDefaults.standard.stringArray(forKey: "trivia.seen") ?? [])
        var unseen = pool.filter { !seen.contains($0.0) }
        if unseen.count < count { seen = []; unseen = pool }
        let picked = Array(unseen.shuffled().prefix(count))
        seen.formUnion(picked.map(\.0))
        UserDefaults.standard.set(Array(seen), forKey: "trivia.seen")
        return picked
    }
}

// MARK: - Kasa Koşusu (runner + memory game)

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

enum VaultTheme {
    /// Indoor heist locations: wall colours, floor, a wall stripe and props shown on shelves/walls.
    struct Look { let name: String; let top: Color; let bottom: Color; let ground: Color; let decor: String; let stripe: Color; let props: [String] }
    static let looks: [Look] = [
        Look(name: "Ofis", top: Color(red: 0.86, green: 0.88, blue: 0.90), bottom: Color(red: 0.95, green: 0.96, blue: 0.97), ground: Color(red: 0.40, green: 0.42, blue: 0.46), decor: "🏢", stripe: Color(red: 0.30, green: 0.55, blue: 0.85), props: ["🗄️", "🖨️", "☕️", "🪴", "📊"]),
        Look(name: "Laboratuvar", top: Color(red: 0.80, green: 0.95, blue: 0.93), bottom: Color(red: 0.93, green: 1.0, blue: 0.98), ground: Color(red: 0.35, green: 0.50, blue: 0.52), decor: "🧪", stripe: Color(red: 0.20, green: 0.75, blue: 0.60), props: ["🧪", "🔬", "⚗️", "🧬", "🧫"]),
        Look(name: "Hastane", top: Color(red: 0.88, green: 0.94, blue: 0.98), bottom: Color(red: 0.97, green: 0.99, blue: 1.0), ground: Color(red: 0.55, green: 0.65, blue: 0.72), decor: "🏥", stripe: Color(red: 0.25, green: 0.65, blue: 0.85), props: ["🩺", "💉", "🩻", "🧴", "🛏️"]),
        Look(name: "Müze", top: Color(red: 0.55, green: 0.12, blue: 0.15), bottom: Color(red: 0.75, green: 0.30, blue: 0.28), ground: Color(red: 0.30, green: 0.20, blue: 0.15), decor: "🏛️", stripe: Color(red: 0.85, green: 0.70, blue: 0.30), props: ["🖼️", "🏺", "🗿", "👑", "🦖"]),
        Look(name: "Banka girişi", top: Color(red: 0.92, green: 0.88, blue: 0.78), bottom: Color(red: 0.98, green: 0.95, blue: 0.88), ground: Color(red: 0.45, green: 0.40, blue: 0.35), decor: "🏦", stripe: Color(red: 0.75, green: 0.60, blue: 0.20), props: ["🏧", "💳", "🧾", "💼", "🪙"]),
        Look(name: "Sunucu odası", top: Color(red: 0.06, green: 0.10, blue: 0.16), bottom: Color(red: 0.12, green: 0.20, blue: 0.30), ground: Color(red: 0.18, green: 0.22, blue: 0.28), decor: "🖥️", stripe: Color(red: 0.10, green: 0.90, blue: 0.60), props: ["🖥️", "💾", "📡", "🔌", "🤖"]),
        Look(name: "Gizli laboratuvar", top: Color(red: 0.12, green: 0.08, blue: 0.20), bottom: Color(red: 0.30, green: 0.15, blue: 0.40), ground: Color(red: 0.20, green: 0.15, blue: 0.25), decor: "☣️", stripe: Color(red: 0.70, green: 0.95, blue: 0.20), props: ["☣️", "🧪", "👽", "🧠", "⚡️"]),
        Look(name: "Oyun salonu", top: Color(red: 0.10, green: 0.25, blue: 0.15), bottom: Color(red: 0.20, green: 0.45, blue: 0.25), ground: Color(red: 0.35, green: 0.10, blue: 0.10), decor: "🕹️", stripe: Color(red: 0.95, green: 0.80, blue: 0.25), props: ["🕹️", "🎳", "🎯", "🎱", "🍿"]),
        Look(name: "Banka koridoru", top: Color(red: 0.25, green: 0.27, blue: 0.32), bottom: Color(red: 0.40, green: 0.42, blue: 0.48), ground: Color(red: 0.15, green: 0.15, blue: 0.18), decor: "🚨", stripe: Color(red: 0.90, green: 0.20, blue: 0.20), props: ["🚨", "📹", "🔒", "🧯", "🚪"]),
        Look(name: "Ana kasa", top: Color(red: 0.20, green: 0.18, blue: 0.10), bottom: Color(red: 0.45, green: 0.38, blue: 0.15), ground: Color(red: 0.25, green: 0.22, blue: 0.18), decor: "💎", stripe: Color(red: 1.0, green: 0.85, blue: 0.30), props: ["💰", "💎", "🪙", "💵", "🏆"]),
    ]
}

enum VaultWords {
    static let pool = ["elma", "anahtar", "zürafa", "şemsiye", "roket", "limon", "kaktüs", "pusula", "fener", "kurabiye",
                       "balina", "gitar", "çorap", "mantar", "kale", "yastık", "ananas", "trompet", "ayna", "karpuz",
                       "penguen", "saat", "bulut", "kertenkele", "pizza", "harita", "mum", "kirpi", "simit", "dürbün",
                       "baykuş", "çaydanlık", "kamyon", "lale", "ahtapot", "zeytin", "kask", "fıstık", "yelken", "robot",
                       "salyangoz", "kazak", "nar", "dinozor", "terlik", "ejderha", "kumbara", "midye", "bisiklet", "papağan"]
    static let counts = [2, 3, 3, 4, 4, 5, 5, 6, 6, 7]
}

struct Segment { var x0: Double; var x1: Double; var y: Double }

struct Hazard: Identifiable {
    enum Kind { case box, roach, pendulum, croc, shark, pot }
    let id = UUID()
    var kind: Kind
    var x: Double
    var y: Double
    var w: Double = 34
    var h: Double = 34
    var vx: Double = 0
    var vy: Double = 0
    var minX: Double = 0
    var maxX: Double = 0
    var phase: Double = 0
    var active = false
    var dead = false
}

@Observable
final class VaultGame {
    enum Phase { case intro, playing, paused, quiz, dead, door, levelDone, gameOver, won }
    enum Difficulty: Int, CaseIterable { case easy, normal, hard
        var title: String { ["Kolay", "Normal", "Zor"][rawValue] }
        var speed: Double { [0.82, 1.0, 1.12][rawValue] }
        var density: Double { [0.75, 1.0, 1.2][rawValue] }
    }
    enum GemColor: Int, CaseIterable { case red, green, blue, yellow
        var name: String { ["kırmızı", "yeşil", "mavi", "sarı"][rawValue] }
        var color: Color { [Color.red, Color.green, Color.blue, Color.yellow][rawValue] }
    }
    struct Gem { var x: Double; var y: Double; var color: GemColor; var taken = false }
    struct Pickup { var x: Double; var y: Double; var taken = false }

    var phase: Phase = .intro
    var level = 1
    var lives = 1
    var keywords: [String] = []
    var choices: [String] = []
    var entered: [String] = []
    var message: String?
    var mistakesThisLevel = 0

    // Settings kept between games
    var difficulty: Difficulty = Difficulty(rawValue: UserDefaults.standard.integer(forKey: "vault.difficulty")) ?? .normal {
        didSet { UserDefaults.standard.set(difficulty.rawValue, forKey: "vault.difficulty") }
    }
    var sound: Bool = UserDefaults.standard.object(forKey: "vault.sound") as? Bool ?? true {
        didSet { UserDefaults.standard.set(sound, forKey: "vault.sound") }
    }
    var woman: Bool = UserDefaults.standard.bool(forKey: "vault.woman") {
        didSet { UserDefaults.standard.set(woman, forKey: "vault.woman") }
    }
    var skin: Int = UserDefaults.standard.integer(forKey: "vault.skin") {
        didSet { UserDefaults.standard.set(skin, forKey: "vault.skin") }
    }
    var totalGems: Int = UserDefaults.standard.integer(forKey: "vault.gems") {
        didSet { UserDefaults.standard.set(totalGems, forKey: "vault.gems") }
    }
    static let skins: [(name: String, emoji: String, cost: Int)] = [("Sade", "", 0), ("Şapka", "🎩", 10), ("Güneş gözlüğü", "🕶️", 30), ("Hırsız maskesi", "🥷", 60), ("Taç", "👑", 100)]

    // Memory difficulty
    var wordsTime: Double? {
        switch difficulty {
        case .easy: nil
        case .normal: 4 + Double(keywords.count) * 1.5
        case .hard: 2 + Double(keywords.count)
        }
    }
    var reverseOrder: Bool { (difficulty == .hard && level % 2 == 0) || (difficulty == .normal && level >= 9) }
    var expected: [String] { reverseOrder ? Array(keywords.reversed()) : keywords }

    // Gems
    var gems: [Gem] = []
    var gemRule: (color: GemColor, only: Bool) = (.green, true)
    var gemsThisLevel = 0
    var ruleText: String { gemRule.only ? "Sadece \(gemRule.color.name.uppercased()) elmasları topla, diğerleri öldürür!" : "\(gemRule.color.name.uppercased()) elmaslara dokunma, diğerlerini topla!" }

    // Shield
    var shields: [Pickup] = []
    var shield = false
    var invulnerable: Double = 0
    var quiz: TriviaQuestion?
    var quizPicked: String?

    // Checkpoint
    var checkpointX: Double = 0
    var checkpointY: Double = 0
    var checkpointReached = false

    // World
    var size = CGSize(width: 390, height: 600)
    var segments: [Segment] = []
    var hazards: [Hazard] = []
    var doorX: Double = 0
    var length: Double = 0
    var groundY: Double = 450

    // Player
    var px: Double = 60
    var py: Double = 450
    var vy: Double = 0
    var jumps = 0
    var runPhase: Double = 0
    var time: Double = 0
    private var last: Date?

    private let synth = AVSpeechSynthesizer()

    var theme: VaultTheme.Look { VaultTheme.looks[(level - 1) % VaultTheme.looks.count] }
    var speed: Double { (170 + Double(level) * 14) * difficulty.speed }
    var progress: Double { min(1, max(0, px / max(1, doorX))) }

    func newGame() {
        level = 1; lives = difficulty == .easy ? 2 : 1
        prepareLevel(newWords: true)
    }

    func prepareLevel(newWords: Bool) {
        if newWords {
            var rng = SystemRandomNumberGenerator()
            keywords = Array(VaultWords.pool.shuffled(using: &rng).prefix(VaultWords.counts[level - 1]))
            mistakesThisLevel = 0
            checkpointReached = false
            gemRule = (GemColor.allCases.randomElement(using: &rng)!, Bool.random(using: &rng))
        }
        build()
        if checkpointReached { px = checkpointX; py = checkpointY }
        entered = []
        message = nil
        shield = false
        phase = .intro
    }

    func start() { last = nil; phase = .playing }
    func pause() { if phase == .playing { phase = .paused } }
    func resume() { if phase == .paused { last = nil; phase = .playing } }

    private func build() {
        let H = Double(size.height)
        groundY = H * 0.78
        var rng = SeededRandom(UInt64(level) * 7919 + 13)
        segments = []; hazards = []; gems = []; shields = []
        var x = 0.0
        segments.append(Segment(x0: -200, x1: 420, y: groundY))
        x = 420
        length = 1700 + Double(level) * 450
        let gapMax = min(150.0, 70 + Double(level) * 8) * (difficulty == .easy ? 0.85 : 1)
        let density = (0.35 + Double(level) * 0.05) * difficulty.density
        var shieldPlaced = 0
        let shieldTarget = level >= 6 ? 2 : 1
        while x < length {
            let roll = Double.random(in: 0...1, using: &rng)
            if roll < 0.18 + Double(level) * 0.01 {
                let w = Double.random(in: 60...gapMax, using: &rng)
                if level >= 3 && Bool.random(using: &rng) {
                    hazards.append(Hazard(kind: .shark, x: x + w / 2 - 17, y: H + 40, w: 34, h: 40, phase: Double.random(in: 0...6, using: &rng)))
                }
                x += w
                continue
            }
            var y = groundY
            if roll < 0.40 && level >= 2 { y = groundY - Double.random(in: 40...70, using: &rng) }
            else if roll < 0.58 && level >= 2 { y = groundY + Double.random(in: 35...55, using: &rng) }
            let w = Double.random(in: 260...480, using: &rng)
            segments.append(Segment(x0: x, x1: x + w, y: y))
            var ox = x + 90
            while ox < x + w - 60 {
                if Double.random(in: 0...1, using: &rng) < density {
                    var kinds: [Hazard.Kind] = [.box, .roach]
                    if level >= 2 { kinds.append(.pot) }
                    if level >= 4 { kinds.append(.pendulum) }
                    if level >= 5 { kinds.append(.croc) }
                    if level >= 6 { kinds += [.roach, .pendulum] }
                    switch kinds.randomElement(using: &rng)! {
                    case .box:
                        let tall = level >= 3 && Bool.random(using: &rng)
                        hazards.append(Hazard(kind: .box, x: ox, y: y - (tall ? 58 : 32), w: 32, h: tall ? 58 : 32))
                    case .roach:
                        let sp = (40 + Double(level) * 8) * difficulty.speed
                        hazards.append(Hazard(kind: .roach, x: ox, y: y - 22, w: 34, h: 22, vx: Bool.random(using: &rng) ? sp : -sp,
                                              minX: max(x + 10, ox - 70), maxX: min(x + w - 44, ox + 70)))
                    case .pot:
                        hazards.append(Hazard(kind: .pot, x: ox, y: -60, w: 30, h: 30, minX: y - 30))
                    case .pendulum:
                        hazards.append(Hazard(kind: .pendulum, x: ox, y: y - 230, w: 34, h: 34, phase: Double.random(in: 0...6, using: &rng)))
                    case .croc:
                        let high = Bool.random(using: &rng)
                        hazards.append(Hazard(kind: .croc, x: ox + 300, y: y - (high ? 120 : 46), w: 46, h: 30, vx: -(110 + Double(level) * 10) * difficulty.speed))
                    case .shark: break
                    }
                    ox += Double.random(in: 150...230, using: &rng) - Double(level) * 5
                } else {
                    // A free spot: gems (on the running line or up in the air) or a shield.
                    if shieldPlaced < shieldTarget && x > length * Double(shieldPlaced + 1) / Double(shieldTarget + 1) {
                        shields.append(Pickup(x: ox + 30, y: y - 100)); shieldPlaced += 1
                    } else {
                        // Gems far enough apart to take one and skip the next: a wrong one on the
                        // running line is jumped over, a wrong one up in the air is run under.
                        let count = Int.random(in: 1...2, using: &rng)
                        for k in 0..<count {
                            let high = Bool.random(using: &rng)
                            gems.append(Gem(x: ox + 30 + Double(k) * 130, y: y - (high ? 105 : 26),
                                            color: GemColor.allCases.randomElement(using: &rng)!))
                        }
                        ox += Double(count - 1) * 130
                    }
                    ox += 160
                }
            }
            x += w
        }
        // Checkpoint on a ground-level piece near the middle.
        let mid = length / 2
        if let cp = segments.filter({ $0.y == groundY && $0.x1 - $0.x0 > 200 }).min(by: { abs($0.x0 - mid) < abs($1.x0 - mid) }) {
            checkpointX = cp.x0 + 50; checkpointY = cp.y
            hazards.removeAll { $0.x > cp.x0 - 20 && $0.x < cp.x0 + 160 && $0.kind != .pendulum }
        }
        if isBossLevel {
            segments.append(Segment(x0: x, x1: x + 1200, y: groundY))
            arenaX = x + 160
            bossHome = arenaX + 300
            bossX = bossHome; bossY = groundY; bossVX = 0; bossVY = 0
            bossHP = level == 5 ? 20 : 3
            bossTimer = 1.4; bossFlat = 0; bossHurt = 0; bossToPlayer = true
            balls = []; bossDefeated = false
            slimeRequest = nil; slimeOptions = []; slimeTimer = 0
            doorX = arenaX + 650
        } else {
            segments.append(Segment(x0: x, x1: x + 520, y: groundY))
            arenaX = .infinity
            bossDefeated = true
            doorX = x + 380
        }
        px = 60; py = groundY; vy = 0; pvx = 0; jumps = 0; time = 0; announcedBoss = false
        gemsThisLevel = 0; invulnerable = 0
    }

    // MARK: Boss state (levels 5 and 10)
    var isBossLevel: Bool { level == 5 || level == 10 }
    var bossName: String { level == 5 ? "Slime Ustası" : "Halay Başı" }
    var bossTip: String {
        level == 5
            ? "TikTok canlı yayınındaki slime ustası malzeme istiyor! “Köpük ekle!”, “Sim ekle!” diye bağırır: ekranın altındaki doğru malzemeye hızlıca bas. Yanlış ya da geç kalırsan slime topu fırlatır, üstünden zıpla. 20 doğru malzemede slime patlar."
            : "Halay başladı! Üç kişilik halay ekibi mendil sallayarak yaklaşıyor. Mendil öbür taraftayken öndekinin kafasına zıpla. Üçünü de oyundan çıkar."
    }
    var arenaX: Double = .infinity
    var inArena: Bool { !bossDefeated && px >= arenaX }
    var bossDefeated = true
    var bossHP = 3
    var bossMaxHP: Int { level == 5 ? 20 : 3 }
    var bossX: Double = 0
    var bossY: Double = 0
    var bossVX: Double = 0
    var bossVY: Double = 0
    var bossHome: Double = 0
    var bossTimer: Double = 0
    var bossFlat: Double = 0
    var bossHurt: Double = 0
    var bossToPlayer = true
    var balls: [Double] = []
    var pvx: Double = 0
    var announcedBoss = false

    // Slime boss: TikTok-live style ingredient requests
    static let ingredients: [(name: String, emoji: String)] = [("Su", "💧"), ("Köpük", "🫧"), ("Sim", "✨"), ("Tutkal", "🧴"), ("Aktivatör", "🧪"),
                                                               ("Boya", "🎨"), ("Köpük boncuk", "⚪️"), ("Kil", "🟤"), ("Tıraş köpüğü", "🪒"), ("Kalp süs", "💖")]
    var slimeRequest: String?
    var slimeOptions: [String] = []
    var slimeTimer: Double = 0
    var slimeTimeLimit: Double = 3
    var slimeDone: Int { 20 - bossHP }

    /// Where the halay leader's handkerchief is.
    var mendil: CGPoint {
        let a = time * 3.2
        return CGPoint(x: bossX + cos(a) * 46, y: bossY - 70 + sin(a) * 28)
    }

    func jump() {
        guard phase == .playing, jumps < 2 else { return }
        vy = jumps == 0 ? -560 : -480
        if inArena && level == 10 { pvx = 190 }
        jumps += 1
        sfx(1104)
    }

    private func nextSlimeRequest() {
        var rng = SystemRandomNumberGenerator()
        let pick = Self.ingredients.shuffled(using: &rng)
        let request = pick[0].name
        slimeRequest = request
        slimeOptions = Array(pick.prefix(4)).map(\.name).shuffled(using: &rng)
        slimeTimeLimit = max(1.5, 3.2 - Double(slimeDone) * 0.08) * (difficulty == .easy ? 1.3 : (difficulty == .hard ? 0.85 : 1))
        slimeTimer = slimeTimeLimit
        say(request + " ekle!")
    }

    func answerSlime(_ option: String) {
        guard phase == .playing, inArena, level == 5, let request = slimeRequest else { return }
        if option == request {
            bossHP -= 1
            bossHurt = 0.25
            sfx(1057)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            slimeRequest = nil
            if bossHP <= 0 { defeatBoss() } else { slimeTimer = 0.35 }
        } else {
            slimeMiss("Yanlış malzeme! 🫠")
        }
    }

    private func slimeMiss(_ text: String) {
        message = text
        balls.append(bossX - 50)
        slimeRequest = nil
        slimeTimer = 0.9
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        say("Iyy, olmadı!")
    }

    /// Runs the boss; returns false if the player died.
    private func stepBoss(_ dt: Double, oldBottom: Double) -> Bool {
        bossHurt = max(0, bossHurt - dt)
        let player = CGRect(x: px - 11, y: py - 50, width: 22, height: 50)
        if level == 5 {
            px = min(px, bossX - 130)
            if slimeRequest == nil {
                slimeTimer -= dt
                if slimeTimer <= 0 { nextSlimeRequest() }
            } else {
                slimeTimer -= dt
                if slimeTimer <= 0 { slimeMiss("Geç kaldın! ⏰") }
            }
            for i in balls.indices { balls[i] -= (240 + Double(slimeDone) * 6) * dt }
            balls.removeAll { $0 < arenaX - 250 }
            for (i, b) in balls.enumerated() where player.intersects(CGRect(x: b - 12, y: groundY - 24, width: 24, height: 24)) {
                if absorb() { balls.remove(at: i); break }
                die("Slime topuna yapıştın 🟢"); return false
            }
        } else {
            let sway = 0.5 + 0.5 * sin(time * (0.9 + Double(3 - bossHP) * 0.2))
            bossX = arenaX + 70 + sway * 260
            bossY = groundY
            if invulnerable == 0 && player.intersects(CGRect(x: mendil.x - 14, y: mendil.y - 14, width: 28, height: 28)) {
                if !absorb() { die("Mendil çarptı 🧣"); return false }
            }
            for k in 0..<bossHP {
                let dancer = CGRect(x: bossX - 16 + Double(k) * 38, y: groundY - 58, width: 32, height: 58)
                guard player.intersects(dancer), bossHurt == 0, invulnerable == 0 else { continue }
                if k == 0 && vy > 0 && oldBottom <= dancer.minY + 14 { hitHalay(); vy = -560; break }
                if absorb() { break }
                die("Halaya kapıldın 💃"); return false
            }
        }
        return true
    }

    private func hitHalay() {
        bossHP -= 1
        bossHurt = 1.0
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        if bossHP <= 0 { defeatBoss() } else { say("Hoppa!") }
    }

    private func defeatBoss() {
        bossDefeated = true
        balls = []
        slimeRequest = nil
        message = level == 5 ? "🟢 Slime patladı! Kasaya koş!" : "💃 Halay dağıldı! Kasaya koş!"
        sfx(1025)
        say(level == 5 ? "Slime patladı!" : "Halay bitti!")
    }

    /// Uses up the shield instead of dying. Returns true if the hit was absorbed.
    private func absorb() -> Bool {
        guard shield else { return false }
        shield = false
        invulnerable = 1.2
        message = "🛡️ Kalkan seni korudu!"
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        return true
    }

    func step(_ date: Date) {
        guard phase == .playing else { last = nil; return }
        let dt = min(1.0 / 30, last.map { date.timeIntervalSince($0) } ?? 0)
        last = date
        guard dt > 0 else { return }
        time += dt
        invulnerable = max(0, invulnerable - dt)
        let H = Double(size.height)

        let oldBottom = py
        if inArena {
            if !announcedBoss {
                announcedBoss = true; message = "⚠️ " + bossName + "!"; say(bossName + " geliyor!")
                if level == 5 { slimeTimer = 1.2 }
            }
            px += pvx * dt
            if vy == 0 && py >= groundY - 0.5 { pvx = 0; px = max(arenaX, px - 140 * dt) }
            px = min(px, arenaX + 560)
        } else {
            px += speed * dt
        }
        vy += 1500 * dt
        py += vy * dt
        runPhase += dt * 12
        for s in segments where px + 10 > s.x0 && px - 10 < s.x1 {
            if vy >= 0 && oldBottom <= s.y + 1 && py >= s.y {
                py = s.y; vy = 0; jumps = 0
            } else if py > s.y + 4 && oldBottom > s.y + 4 && abs(px - s.x0) < 14 {
                die("Duvara çarptın!"); return
            }
        }
        if py > H + 60 { die("Çukura düştün!"); return }

        if !checkpointReached && px >= checkpointX && checkpointX > 0 {
            checkpointReached = true
            message = "🚩 Kontrol noktası! Ölürsen buradan devam edersin."
            sfx(1057)
        }

        let player = CGRect(x: px - 11, y: py - 50, width: 22, height: 50)

        // Gems
        for i in gems.indices where !gems[i].taken {
            let g = gems[i]
            guard player.intersects(CGRect(x: g.x - 11, y: g.y - 11, width: 22, height: 22)) else { continue }
            let good = gemRule.only ? g.color == gemRule.color : g.color != gemRule.color
            if good {
                gems[i].taken = true; gemsThisLevel += 1; totalGems += 1; sfx(1057)
            } else if invulnerable == 0 {
                gems[i].taken = true
                if !absorb() { die("Yanlış elmas! \(g.color.name.capitalized) elmas tuzaktı 💎"); return }
            }
        }

        // Shield pickups: answer a question to earn it
        for i in shields.indices where !shields[i].taken {
            let s = shields[i]
            guard player.intersects(CGRect(x: s.x - 16, y: s.y - 16, width: 32, height: 32)) else { continue }
            shields[i].taken = true
            quiz = TriviaBank.freshGeneral(1).first.map { TriviaQuestion(text: $0.0, options: ([$0.1] + $0.2).shuffled(), answer: $0.1) }
            quizPicked = nil
            phase = .quiz
            return
        }

        for i in hazards.indices where !hazards[i].dead {
            var hz = hazards[i]
            switch hz.kind {
            case .roach:
                hz.x += hz.vx * dt
                if hz.x < hz.minX || hz.x > hz.maxX { hz.vx = -hz.vx; hz.x = min(max(hz.x, hz.minX), hz.maxX) }
            case .pendulum:
                hz.active = true
            case .croc:
                if !hz.active && hz.x - px < 650 { hz.active = true }
                if hz.active { hz.x += hz.vx * dt }
            case .shark:
                let t = time * 1.6 + hz.phase
                hz.y = H + 40 - (sin(t) * 0.5 + 0.5) * (H + 40 - (groundY - 150))
            case .pot:
                // Drop early enough to land ~0.6 s before the runner arrives; then it is a pot to jump over.
                let fallTime = (2 * (hz.minX - hz.y) / 900).squareRoot()
                if !hz.active && hz.x - px < speed * (fallTime + 0.6) + 40 { hz.active = true }
                if hz.active && hz.y < hz.minX {
                    hz.vy += 900 * dt; hz.y = min(hz.minX, hz.y + hz.vy * dt)
                }
            case .box: break
            }
            hazards[i] = hz

            let rect: CGRect
            if hz.kind == .pendulum {
                let p = pendulumPoint(hz)
                rect = CGRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32)
            } else {
                rect = CGRect(x: hz.x, y: hz.y, width: hz.w, height: hz.h).insetBy(dx: 3, dy: 3)
            }
            guard player.intersects(rect), invulnerable == 0 else { continue }
            if hz.kind == .roach && vy > 0 && oldBottom <= hz.y + 8 {
                hazards[i].dead = true
                vy = -420
                say("Lü lü lü, doktor yok mu?")
                message = "🪳 “Lü lü lü, doktor yok muu?”"
                Task { @MainActor in try? await Task.sleep(for: .seconds(2)); if self.message?.hasPrefix("🪳") == true { self.message = nil } }
                continue
            }
            if absorb() { if hz.kind == .roach || hz.kind == .pot || hz.kind == .croc { hazards[i].dead = true }; continue }
            switch hz.kind {
            case .roach: die("Hamam böceği seni yakaladı 🪳")
            case .pendulum: die("Balta denk geldi 🪓")
            case .croc: die("Bombacı timsah! 🐊💣")
            case .shark: die("Spor ayakkabılı köpekbalığı 🦈👟")
            case .pot: die("Kafana saksı düştü 🪴")
            case .box: die("Tehlikeli kutuya çarptın ⚠️")
            }
            return
        }

        if isBossLevel && !bossDefeated && px >= arenaX {
            if !stepBoss(dt, oldBottom: oldBottom) { return }
        }

        if px >= doorX && bossDefeated {
            phase = .door
            var rng = SystemRandomNumberGenerator()
            let decoys = VaultWords.pool.filter { !keywords.contains($0) }.shuffled(using: &rng).prefix(min(4, 2 + level / 3))
            choices = (keywords + decoys).shuffled(using: &rng)
            entered = []
        }
    }

    func answerQuiz(_ option: String) {
        guard phase == .quiz, let q = quiz, quizPicked == nil else { return }
        quizPicked = option
        if option == q.answer { shield = true; sfx(1025) } else { sfx(1073) }
    }

    func closeQuiz() {
        message = shield ? "🛡️ Kalkan aktif! Bir çarpmaya dayanır." : "Kalkan kaçtı 😕"
        quiz = nil
        last = nil
        phase = .playing
    }

    func pendulumPoint(_ hz: Hazard) -> CGPoint {
        let angle = sin(time * (1.6 + Double(level) * 0.08) + hz.phase) * 1.05
        let len = 190.0
        return CGPoint(x: hz.x + sin(angle) * len, y: hz.y + cos(angle) * len)
    }

    private func die(_ why: String) {
        lives -= 1
        mistakesThisLevel += 1
        message = why
        sfx(1073)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        phase = lives <= 0 ? .gameOver : .dead
        if phase == .gameOver { GameScores.record("vault", level - 1) }
    }

    func retry() { prepareLevel(newWords: false) }

    func pick(_ word: String) {
        guard phase == .door else { return }
        entered.append(word)
        if entered.count == keywords.count {
            if entered == expected {
                if mistakesThisLevel == 0 { lives += 1 }
                GameScores.record("vault", level)
                sfx(1025)
                say("Kasa açıldı!")
                phase = level == 10 ? .won : .levelDone
            } else {
                lives -= 1
                mistakesThisLevel += 1
                sfx(1073)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                if lives <= 0 { message = "Yanlış şifre!"; phase = .gameOver; GameScores.record("vault", level - 1) }
                else { message = "Yanlış sıra! 1 can gitti."; entered = [] }
            }
        }
    }

    func undo() { if !entered.isEmpty { entered.removeLast() } }

    func nextLevel() { level += 1; prepareLevel(newWords: true) }

    private func sfx(_ id: SystemSoundID) { if sound { AudioServicesPlaySystemSound(id) } }

    private func say(_ text: String) {
        guard sound else { return }
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "tr-TR")
        u.rate = 0.5
        u.pitchMultiplier = 1.5
        synth.stopSpeaking(at: .immediate)
        synth.speak(u)
    }
}

struct VaultRunGame: View {
    @State private var game = VaultGame()
    @AppStorage("vaultHelpSeen") private var helpSeen = false
    @State private var showHelp = false
    @State private var wordsLeft: Double = 0
    @State private var wordsHidden = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { geo in
            ZStack {
                TimelineView(.animation(paused: game.phase != .playing)) { timeline in
                    Canvas { context, size in draw(context, size) }
                        .onChange(of: timeline.date) { _, date in game.step(date) }
                }
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { game.jump() }

                VStack(spacing: 8) {
                    hud
                    if game.phase == .playing && !game.inArena {
                        Text(game.ruleText).font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(game.gemRule.color.color.opacity(0.85), in: Capsule())
                            .foregroundStyle(game.gemRule.color == .yellow ? .black : .white)
                    }
                    if let message = game.message, game.phase == .playing {
                        Text(message).font(.headline).padding(10).background(.ultraThinMaterial, in: Capsule())
                    }
                    Spacer()
                    if game.phase == .playing && game.inArena && game.level == 5 { slimePanel }
                }.padding()

                overlay
            }
            .onAppear {
                showHelp = false
                game.size = geo.size
                game.newGame()
            }
            .onChange(of: scenePhase) { _, value in if value != .active { game.pause() } }
        }
        .navigationTitle("Kasa Koşusu").navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    private var hud: some View {
        HStack(spacing: 10) {
            Button { game.pause() } label: { Image(systemName: "pause.circle.fill").font(.title2) }
                .foregroundStyle(.primary).disabled(game.phase != .playing).accessibilityLabel("Duraklat")
            Text("Bölüm \(game.level)").font(.headline)
            Text(game.theme.decor).font(.subheadline)
            Spacer()
            if game.shield { Text("🛡️") }
            Label("\(game.gemsThisLevel)", systemImage: "diamond.fill").font(.subheadline.bold()).foregroundStyle(game.gemRule.color.color)
            Text(String(repeating: "❤️", count: max(0, min(game.lives, 6))) + (game.lives > 6 ? "+\(game.lives - 6)" : ""))
        }
        .padding(10).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .bottom) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(accent).frame(width: g.size.width * game.progress, height: 3)
                    if game.checkpointX > 0 {
                        Text("🚩").font(.system(size: 10)).offset(x: g.size.width * min(1, game.checkpointX / max(1, game.doorX)) - 5, y: -6)
                    }
                }
            }.frame(height: 3).padding(.horizontal, 10)
        }
    }

    /// TikTok-live style: the slime master shouts an ingredient, tap it in time.
    private var slimePanel: some View {
        VStack(spacing: 10) {
            if let request = game.slimeRequest {
                Text("“\(request) ekle!”").font(.title2.weight(.black))
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.green.opacity(0.85), in: Capsule()).foregroundStyle(.white)
                ProgressView(value: max(0, game.slimeTimer), total: game.slimeTimeLimit).tint(.green)
            } else {
                Text("Slime ustası düşünüyor…").font(.headline).padding(8).background(.ultraThinMaterial, in: Capsule())
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(game.slimeOptions, id: \.self) { option in
                    let emoji = VaultGame.ingredients.first { $0.name == option }?.emoji ?? ""
                    Button { game.answerSlime(option) } label: {
                        Text(emoji + " " + option).font(.headline).foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }.disabled(game.slimeRequest == nil)
                }
            }
            Text("\(game.slimeDone)/20 malzeme · Slime toplarının üstünden zıplamak için ekranın üst kısmına dokun")
                .font(.caption2.bold()).padding(6).background(.ultraThinMaterial, in: Capsule())
        }
    }

    @ViewBuilder private var overlay: some View {
        switch game.phase {
        case .intro:
            card {
                Text("Bölüm \(game.level) · \(game.theme.name)").font(.title2.bold())
                if game.level == 1 {
                    Picker("Zorluk", selection: Binding(get: { game.difficulty }, set: { game.difficulty = $0; game.newGame() })) {
                        ForEach(VaultGame.Difficulty.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                }
                Text(game.reverseOrder ? "Bu kelimeleri ezberle. Kasa bu sefer TERS SIRAYLA soracak!" : "Bu kelimeleri sırasıyla ezberle. Sondaki kasa kapısı bunları soracak.")
                    .font(.subheadline).foregroundStyle(game.reverseOrder ? .red : .secondary).multilineTextAlignment(.center)
                VStack(spacing: 8) {
                    ForEach(Array(game.keywords.enumerated()), id: \.offset) { i, word in
                        Text(wordsHidden ? "\(i + 1). • • •" : "\(i + 1). \(word)").font(.title3.bold())
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(accent.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                if game.wordsTime != nil {
                    Text(wordsHidden ? "Süre doldu, kelimeler gizlendi 🙈" : "Kelimeler \(Int(wordsLeft.rounded(.up))) sn sonra gizlenecek")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Image(systemName: "diamond.fill").foregroundStyle(game.gemRule.color.color)
                    Text(game.ruleText).font(.subheadline.bold())
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(game.gemRule.color.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                DisclosureGroup(isExpanded: $showHelp) {
                    VStack(alignment: .leading, spacing: 6) {
                        helpRow("👆", "Dokun: zıpla. Havada bir daha: çift zıpla")
                        helpRow("💎", "Doğru renk elması al, yanlışın üstünden atla")
                        helpRow("🪳", "Engellere çarpma, böceklerin üstüne zıpla")
                        helpRow("🔐", "Sonda kasaya kelimeleri sırayla gir")
                    }.padding(.top, 6)
                } label: {
                    Text("Nasıl oynanır?").font(.subheadline.bold())
                }
                .padding(10).background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                if game.isBossLevel {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("⚠️ Bölüm sonu canavarı: \(game.bossName)").font(.subheadline.bold())
                        Text(game.bossTip).font(.caption)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }
                skinPicker
                bigButton(wordsHidden || game.wordsTime == nil ? "Ezberledim, başla" : "Ezberledim, başla") {
                    helpSeen = true; showHelp = false; wordsHidden = false; game.start()
                }
            }
            .task(id: "\(game.level)-\(game.keywords.joined())-\(game.difficulty.rawValue)") {
                wordsHidden = false
                guard let limit = game.wordsTime else { return }
                wordsLeft = limit
                while wordsLeft > 0 && !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    wordsLeft -= 0.2
                }
                if !Task.isCancelled { wordsHidden = true }
            }
        case .paused:
            card {
                Text("⏸️ Duraklatıldı").font(.title2.bold())
                Toggle("Ses", isOn: Binding(get: { game.sound }, set: { game.sound = $0 })).tint(accent)
                bigButton("Devam et") { game.resume() }
                Button("Bölümü baştan başlat") { game.prepareLevel(newWords: false) }.font(.subheadline.bold())
            }
        case .quiz:
            if let q = game.quiz {
                card {
                    Text("🛡️ Kalkan sorusu").font(.title3.bold())
                    Text("Bilirsen bir çarpmaya dayanan kalkan senin.").font(.caption).foregroundStyle(.secondary)
                    Text(q.text).font(.headline).multilineTextAlignment(.center)
                    ForEach(q.options, id: \.self) { option in
                        Button { game.answerQuiz(option) } label: {
                            HStack {
                                Text(option).font(.subheadline.bold())
                                Spacer()
                                if game.quizPicked != nil && option == q.answer { Image(systemName: "checkmark.circle.fill") }
                                else if game.quizPicked == option { Image(systemName: "xmark.circle.fill") }
                            }
                            .foregroundStyle(.primary).padding(12).frame(maxWidth: .infinity)
                            .background(quizColor(option, q), in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).disabled(game.quizPicked != nil)
                    }
                    if game.quizPicked != nil {
                        bigButton(game.shield ? "Kalkanı tak, devam" : "Devam") { game.closeQuiz() }
                    }
                }
            }
        case .dead:
            card {
                Text("💥").font(.system(size: 54))
                Text(game.message ?? "").font(.title3.bold()).multilineTextAlignment(.center)
                Text("Kalan can: \(game.lives)").foregroundStyle(.secondary)
                if game.checkpointReached { Text("🚩 Kontrol noktasından devam edeceksin.").font(.caption).foregroundStyle(.secondary) }
                bigButton("Tekrar dene") { game.retry() }
            }
        case .door:
            card {
                Text("🔐 Kasa kapısı").font(.title2.bold())
                Text(game.reverseOrder ? "Kelimeleri TERS sırayla seç!" : "Kelimeleri doğru sırayla seç.")
                    .font(.subheadline.bold()).foregroundStyle(game.reverseOrder ? .red : .secondary)
                HStack(spacing: 6) {
                    ForEach(0..<game.keywords.count, id: \.self) { i in
                        Text(i < game.entered.count ? game.entered[i] : "•")
                            .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(i < game.entered.count ? accent : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                if let message = game.message { Text(message).font(.subheadline.bold()).foregroundStyle(.red) }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(game.choices, id: \.self) { word in
                        Button(word) { game.pick(word) }
                            .font(.subheadline.bold()).foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                            .disabled(game.entered.contains(word))
                            .opacity(game.entered.contains(word) ? 0.35 : 1)
                    }
                }
                Button("Son seçimi sil") { game.undo() }.font(.footnote.bold()).disabled(game.entered.isEmpty)
            }
        case .levelDone:
            card {
                Text("🎉 Kasa açıldı!").font(.title2.bold())
                Text(game.mistakesThisLevel == 0 ? "Hatasız geçtin, +1 can kazandın!" : "Bölüm tamam.").foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    Label("\(game.gemsThisLevel)", systemImage: "diamond.fill").foregroundStyle(game.gemRule.color.color)
                    Text("❤️ \(game.lives)")
                }.font(.headline)
                Text("Toplam elmas: \(game.totalGems)").font(.caption).foregroundStyle(.secondary)
                bigButton("Bölüm \(game.level + 1)") { game.nextLevel() }
            }
        case .gameOver:
            card {
                Text("☠️ Oyun bitti").font(.title2.bold())
                Text(game.message ?? "").multilineTextAlignment(.center)
                if !game.keywords.isEmpty {
                    Text("Doğru sıra: " + game.expected.joined(separator: " → ")).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                Text("Rekor: \(GameScores.best("vault")). bölüm").font(.subheadline.bold())
                bigButton("Baştan başla") { game.newGame() }
            }
        case .won:
            card {
                Text("🏆").font(.system(size: 60))
                Text("10 bölümün hepsini bitirdin!").font(.title2.bold()).multilineTextAlignment(.center)
                Text("Hafızan kasa gibi. Toplam elmas: \(game.totalGems)").foregroundStyle(.secondary)
                bigButton("Yeniden oyna") { game.newGame() }
            }
        case .playing:
            EmptyView()
        }
    }

    private var skinPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Karakter", selection: Binding(get: { game.woman }, set: { game.woman = $0 })) {
                Text("👨 Erkek").tag(false)
                Text("👩 Kadın").tag(true)
            }.pickerStyle(.segmented)
            Text("Görünüm · 💎 \(game.totalGems)").font(.caption.bold()).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(Array(VaultGame.skins.enumerated()), id: \.offset) { i, s in
                    let open = game.totalGems >= s.cost
                    Button { if open { game.skin = i } } label: {
                        VStack(spacing: 2) {
                            Text(s.emoji.isEmpty ? "🙂" : s.emoji).font(.title3)
                            Text(open ? s.name : "\(s.cost)💎").font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(game.skin == i ? accent.opacity(0.5) : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                        .opacity(open ? 1 : 0.45)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func quizColor(_ option: String, _ q: TriviaQuestion) -> Color {
        guard let picked = game.quizPicked else { return Color(.secondarySystemBackground) }
        if option == q.answer { return Color.green.opacity(0.25) }
        if option == picked { return Color.red.opacity(0.25) }
        return Color(.secondarySystemBackground)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            // Fits on screen when short; scrolls when the word list and help are long.
            ViewThatFits(in: .vertical) {
                VStack(spacing: 14) { content() }.padding(22)
                ScrollView { VStack(spacing: 14) { content() }.padding(22) }
            }
            .frame(maxWidth: 360)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 26))
            .padding(20)
        }
    }

    private func helpRow(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(icon).frame(width: 34, alignment: .leading)
            Text(text).font(.caption)
        }
    }

    private func bigButton(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(.black)
                .frame(maxWidth: .infinity).padding(.vertical, 14).background(accent, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func draw(_ base: GraphicsContext, _ size: CGSize) {
        var context = base
        let look = game.theme
        let cam = game.px - Double(size.width) * 0.3
        // Sky
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: [look.top, look.bottom]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        // Indoor walls: panels, a coloured stripe, ceiling lights and props on shelves (parallax).
        let W = Double(size.width)
        let panel = 140.0
        var px0 = -(cam * 0.5).truncatingRemainder(dividingBy: panel)
        while px0 < W + panel {
            var seam = Path(); seam.move(to: CGPoint(x: px0, y: 0)); seam.addLine(to: CGPoint(x: px0, y: game.groundY))
            context.stroke(seam, with: .color(.black.opacity(0.08)), lineWidth: 2)
            context.fill(Path(roundedRect: CGRect(x: px0 + 40, y: 14, width: 60, height: 7), cornerRadius: 3), with: .color(.white.opacity(0.75)))
            px0 += panel
        }
        context.fill(Path(CGRect(x: 0, y: game.groundY - 150, width: W, height: 8)), with: .color(look.stripe.opacity(0.7)))
        let spacing = 210.0
        let shift = cam * 0.6
        var i = Int(floor(shift / spacing)) - 1
        while Double(i) * spacing - shift < W + spacing {
            let x = Double(i) * spacing - shift
            let shelfY = game.groundY - 95 - Double(abs(i) % 2) * 45
            context.fill(Path(CGRect(x: x - 34, y: shelfY + 18, width: 68, height: 5)), with: .color(.black.opacity(0.18)))
            context.opacity = 0.75
            context.draw(Text(look.props[abs(i) % look.props.count]).font(.system(size: 30)), at: CGPoint(x: x, y: shelfY))
            context.opacity = 1
            i += 1
        }
        // Ground
        for s in game.segments {
            let rx = s.x0 - cam
            guard rx < Double(size.width), s.x1 - cam > 0 else { continue }
            let rect = CGRect(x: rx, y: s.y, width: s.x1 - s.x0, height: Double(size.height) - s.y + 40)
            context.fill(Path(rect), with: .color(look.ground))
            // Floor tiles
            var tx = rx - (s.x0 - floor(s.x0 / 48) * 48)
            while tx < rx + (s.x1 - s.x0) {
                if tx > rx {
                    var line = Path(); line.move(to: CGPoint(x: tx, y: s.y)); line.addLine(to: CGPoint(x: tx, y: s.y + 28))
                    context.stroke(line, with: .color(.white.opacity(0.10)), lineWidth: 1.5)
                }
                tx += 48
            }
            context.fill(Path(CGRect(x: rx, y: s.y, width: s.x1 - s.x0, height: 5)), with: .color(look.stripe.opacity(0.8)))
        }
        // Door
        let dx = game.doorX - cam
        if dx < Double(size.width) + 60 {
            let door = CGRect(x: dx, y: game.groundY - 110, width: 70, height: 110)
            context.fill(Path(roundedRect: door, cornerRadius: 10), with: .color(Color(white: 0.55)))
            context.stroke(Path(roundedRect: door, cornerRadius: 10), with: .color(.black.opacity(0.6)), lineWidth: 3)
            context.stroke(Path(ellipseIn: CGRect(x: dx + 17, y: game.groundY - 82, width: 36, height: 36)), with: .color(accent), lineWidth: 5)
            context.draw(Text("🔐").font(.system(size: 22)), at: CGPoint(x: dx + 35, y: game.groundY - 64))
        }
        // Hazards
        for hz in game.hazards where !hz.dead {
            let hx = hz.x - cam
            guard hx > -260, hx < Double(size.width) + 260 else { continue }
            switch hz.kind {
            case .box:
                // A clearly deadly crate: red with yellow warning stripes, a pulsing glow and a hazard sign.
                let r = CGRect(x: hx, y: hz.y, width: hz.w, height: hz.h)
                let pulse = 0.35 + 0.25 * sin(game.time * 6 + hz.x)
                context.fill(Path(roundedRect: r.insetBy(dx: -4, dy: -4), cornerRadius: 7), with: .color(Color.red.opacity(pulse)))
                context.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(Color(red: 0.85, green: 0.12, blue: 0.10)))
                var stripes = context
                stripes.clip(to: Path(roundedRect: r, cornerRadius: 4))
                var sx0 = r.minX - r.height
                while sx0 < r.maxX {
                    var band = Path()
                    band.move(to: CGPoint(x: sx0, y: r.maxY)); band.addLine(to: CGPoint(x: sx0 + 8, y: r.maxY))
                    band.addLine(to: CGPoint(x: sx0 + 8 + r.height, y: r.minY)); band.addLine(to: CGPoint(x: sx0 + r.height, y: r.minY))
                    stripes.fill(band, with: .color(Color.yellow.opacity(0.85)))
                    sx0 += 16
                }
                context.stroke(Path(roundedRect: r, cornerRadius: 4), with: .color(.black.opacity(0.6)), lineWidth: 2)
                context.draw(Text(hz.h > 40 ? "☠️" : "⚠️").font(.system(size: 18)), at: CGPoint(x: r.midX, y: r.midY))
            case .roach:
                var c = context
                if hz.vx > 0 { c.translateBy(x: hx + hz.w / 2, y: 0); c.scaleBy(x: -1, y: 1); c.translateBy(x: -(hx + hz.w / 2), y: 0) }
                c.draw(Text("🪳").font(.system(size: 30)), at: CGPoint(x: hx + hz.w / 2, y: hz.y + hz.h / 2))
            case .pendulum:
                let p = game.pendulumPoint(hz)
                var line = Path(); line.move(to: CGPoint(x: hx, y: hz.y)); line.addLine(to: CGPoint(x: p.x - cam, y: p.y))
                context.stroke(line, with: .color(.gray), lineWidth: 3)
                context.fill(Path(ellipseIn: CGRect(x: hx - 5, y: hz.y - 5, width: 10, height: 10)), with: .color(.gray))
                context.draw(Text("🪓").font(.system(size: 34)), at: CGPoint(x: p.x - cam, y: p.y))
            case .croc:
                context.draw(Text("🐊").font(.system(size: 36)), at: CGPoint(x: hx + 22, y: hz.y + 14))
                context.draw(Text("💣").font(.system(size: 18)), at: CGPoint(x: hx + 26, y: hz.y + 34))
            case .shark:
                context.draw(Text("🦈").font(.system(size: 38)), at: CGPoint(x: hx + 17, y: hz.y + 16))
                context.draw(Text("👟").font(.system(size: 16)), at: CGPoint(x: hx + 30, y: hz.y + 38))
            case .pot:
                // While falling: a growing shadow and a warning where it will land.
                if hz.y < hz.minX - 1 {
                    let near = hz.active ? min(1, max(0.2, (hz.y + 60) / max(1, hz.minX + 60))) : 0.25
                    let w = 14 + 26 * near
                    context.fill(Path(ellipseIn: CGRect(x: hx + 15 - w / 2, y: hz.minX + 26, width: w, height: 7)), with: .color(.black.opacity(0.35 * near + 0.1)))
                    if hz.active { context.draw(Text("⚠️").font(.system(size: 14)), at: CGPoint(x: hx + 15, y: hz.minX + 8)) }
                }
                context.draw(Text("🪴").font(.system(size: 30)), at: CGPoint(x: hx + 15, y: hz.y + 15))
            }
        }
        // Checkpoint flag
        if game.checkpointX > 0 {
            let fx = game.checkpointX - cam
            if fx > -40 && fx < Double(size.width) + 40 {
                var pole = Path(); pole.move(to: CGPoint(x: fx, y: game.checkpointY)); pole.addLine(to: CGPoint(x: fx, y: game.checkpointY - 70))
                context.stroke(pole, with: .color(.gray), lineWidth: 3)
                var flag = Path()
                flag.move(to: CGPoint(x: fx, y: game.checkpointY - 70)); flag.addLine(to: CGPoint(x: fx + 30, y: game.checkpointY - 60))
                flag.addLine(to: CGPoint(x: fx, y: game.checkpointY - 50)); flag.closeSubpath()
                context.fill(flag, with: .color(game.checkpointReached ? .green : .red))
            }
        }
        // Gems
        for g in game.gems where !g.taken {
            let gx = g.x - cam
            guard gx > -30, gx < Double(size.width) + 30 else { continue }
            let bob = sin(game.time * 4 + g.x) * 3
            var d = Path()
            d.move(to: CGPoint(x: gx, y: g.y - 11 + bob)); d.addLine(to: CGPoint(x: gx + 9, y: g.y - 3 + bob))
            d.addLine(to: CGPoint(x: gx, y: g.y + 11 + bob)); d.addLine(to: CGPoint(x: gx - 9, y: g.y - 3 + bob)); d.closeSubpath()
            context.fill(d, with: .color(g.color.color))
            context.stroke(d, with: .color(.white.opacity(0.8)), lineWidth: 1.5)
            var shine = Path(); shine.move(to: CGPoint(x: gx - 4, y: g.y - 3 + bob)); shine.addLine(to: CGPoint(x: gx, y: g.y - 8 + bob))
            context.stroke(shine, with: .color(.white.opacity(0.9)), lineWidth: 2)
        }
        // Shield pickups
        for s in game.shields where !s.taken {
            let sx2 = s.x - cam
            guard sx2 > -30, sx2 < Double(size.width) + 30 else { continue }
            let glow = 0.4 + 0.3 * sin(game.time * 5)
            context.fill(Path(ellipseIn: CGRect(x: sx2 - 20, y: s.y - 20, width: 40, height: 40)), with: .color(Color.cyan.opacity(glow)))
            context.draw(Text("🛡️").font(.system(size: 26)), at: CGPoint(x: sx2, y: s.y))
            context.draw(Text("?").font(.system(size: 12, weight: .black)), at: CGPoint(x: sx2 + 14, y: s.y - 14))
        }
        // Boss
        if game.isBossLevel && !game.bossDefeated {
            context.opacity = game.bossHurt > 0 && Int(game.bossHurt * 10) % 2 == 0 ? 0.35 : 1
            if game.level == 5 {
                // Wobbling slime that grows a little with every ingredient.
                let grow = 1 + Double(game.slimeDone) * 0.025
                let squash = 1 + sin(game.time * 5) * 0.06 + (game.bossHurt > 0 ? 0.12 : 0)
                let w = 96 * grow / squash, h = 66 * grow * squash
                let r = CGRect(x: game.bossX - cam - w / 2, y: game.bossY - h, width: w, height: h)
                context.fill(Path(roundedRect: r, cornerRadius: h * 0.45), with: .color(Color(red: 0.35, green: 0.85, blue: 0.35)))
                context.fill(Path(ellipseIn: CGRect(x: r.minX + w * 0.25, y: r.minY + h * 0.25, width: 12, height: 14)), with: .color(.white))
                context.fill(Path(ellipseIn: CGRect(x: r.minX + w * 0.55, y: r.minY + h * 0.25, width: 12, height: 14)), with: .color(.white))
                context.fill(Path(ellipseIn: CGRect(x: r.minX + w * 0.25 + 2, y: r.minY + h * 0.25 + 4, width: 6, height: 7)), with: .color(.black))
                context.fill(Path(ellipseIn: CGRect(x: r.minX + w * 0.55 + 2, y: r.minY + h * 0.25 + 4, width: 6, height: 7)), with: .color(.black))
                context.draw(Text("👑").font(.system(size: 22)), at: CGPoint(x: r.midX, y: r.minY - 6))
                for b in game.balls {
                    context.fill(Path(ellipseIn: CGRect(x: b - cam - 12, y: game.groundY - 24, width: 24, height: 24)),
                                 with: .color(Color(red: 0.45, green: 0.9, blue: 0.4)))
                }
            } else {
                let dancers = ["🕺", "💃", "🕺"]
                for k in 0..<game.bossHP {
                    let bounce = sin(game.time * 6 + Double(k)) * 4
                    context.draw(Text(dancers[k]).font(.system(size: 48)),
                                 at: CGPoint(x: game.bossX - cam + Double(k) * 38, y: game.groundY - 30 + bounce))
                }
                context.draw(Text("🧣").font(.system(size: 28)), at: CGPoint(x: game.mendil.x - cam, y: game.mendil.y))
            }
            context.opacity = 1
            // Boss health bar
            let barW = 110.0
            let bar = CGRect(x: game.bossX - cam - barW / 2, y: game.bossY - 150, width: barW, height: 9)
            context.fill(Path(roundedRect: bar, cornerRadius: 4), with: .color(.black.opacity(0.3)))
            context.fill(Path(roundedRect: CGRect(x: bar.minX, y: bar.minY, width: barW * Double(game.bossHP) / Double(game.bossMaxHP), height: 9), cornerRadius: 4),
                         with: .color(.red))
        }

        // Stick figure
        let sx = game.px - cam
        let feet = game.py
        let ink = look.top.luminanceIsDark ? Color.white : Color.black
        let swing = game.vy == 0 ? sin(game.runPhase) * 9 : 6
        var body = Path()
        body.addEllipse(in: CGRect(x: sx - 8, y: feet - 50, width: 16, height: 16))
        body.move(to: CGPoint(x: sx, y: feet - 34)); body.addLine(to: CGPoint(x: sx, y: feet - 16))
        body.move(to: CGPoint(x: sx, y: feet - 16)); body.addLine(to: CGPoint(x: sx + swing, y: feet))
        body.move(to: CGPoint(x: sx, y: feet - 16)); body.addLine(to: CGPoint(x: sx - swing, y: feet))
        body.move(to: CGPoint(x: sx, y: feet - 29)); body.addLine(to: CGPoint(x: sx + 10, y: feet - 22 - swing / 2))
        body.move(to: CGPoint(x: sx, y: feet - 29)); body.addLine(to: CGPoint(x: sx - 10, y: feet - 22 + swing / 2))
        context.stroke(body, with: .color(ink), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        var hair = Path()
        if game.woman {
            // Long hair with a ponytail swinging behind, and a skirt.
            hair.move(to: CGPoint(x: sx - 8, y: feet - 44)); hair.addQuadCurve(to: CGPoint(x: sx + 7, y: feet - 49), control: CGPoint(x: sx - 2, y: feet - 54))
            let sway = sin(game.runPhase) * 4
            hair.move(to: CGPoint(x: sx - 7, y: feet - 46))
            hair.addQuadCurve(to: CGPoint(x: sx - 18, y: feet - 30 + sway), control: CGPoint(x: sx - 16, y: feet - 46))
            hair.move(to: CGPoint(x: sx - 5, y: feet - 44))
            hair.addQuadCurve(to: CGPoint(x: sx - 14, y: feet - 28 + sway), control: CGPoint(x: sx - 12, y: feet - 42))
            var skirt = Path()
            skirt.move(to: CGPoint(x: sx - 2, y: feet - 22)); skirt.addLine(to: CGPoint(x: sx + 2, y: feet - 22))
            skirt.addLine(to: CGPoint(x: sx + 9, y: feet - 11)); skirt.addLine(to: CGPoint(x: sx - 9, y: feet - 11)); skirt.closeSubpath()
            context.fill(skirt, with: .color(Color.pink.opacity(0.85)))
        } else {
            // Messy short hair blowing back while running
            for k in 0..<5 {
                let a = Double(k) * 0.45 - 0.2
                let root = CGPoint(x: sx - 6 + Double(k) * 3, y: feet - 49 + abs(Double(k) - 2) * 1.2)
                hair.move(to: root)
                hair.addLine(to: CGPoint(x: root.x - 7 - cos(a) * 3, y: root.y - 5 - sin(a + game.runPhase) * 1.5))
            }
        }
        context.stroke(hair, with: .color(Color(red: 0.35, green: 0.22, blue: 0.12)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        // Phone in the front hand, screen glowing
        let hand = CGPoint(x: sx + 10, y: feet - 22 - swing / 2)
        let phone = CGRect(x: hand.x - 1, y: hand.y - 11, width: 8, height: 13)
        context.fill(Path(roundedRect: phone, cornerRadius: 2), with: .color(.black))
        context.fill(Path(roundedRect: phone.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 1), with: .color(accent))
        // Chosen look: hat, sunglasses, mask or crown
        let look2 = VaultGame.skins[min(max(0, game.skin), VaultGame.skins.count - 1)]
        switch game.skin {
        case 1: context.draw(Text(look2.emoji).font(.system(size: 18)), at: CGPoint(x: sx, y: feet - 54))
        case 2: context.draw(Text(look2.emoji).font(.system(size: 13)), at: CGPoint(x: sx + 1, y: feet - 43))
        case 3: context.draw(Text(look2.emoji).font(.system(size: 18)), at: CGPoint(x: sx, y: feet - 42))
        case 4: context.draw(Text(look2.emoji).font(.system(size: 15)), at: CGPoint(x: sx, y: feet - 56))
        default: break
        }
        // Shield bubble and blink while protected
        if game.shield {
            context.stroke(Path(ellipseIn: CGRect(x: sx - 22, y: feet - 60, width: 44, height: 64)),
                           with: .color(Color.cyan.opacity(0.5 + 0.3 * sin(game.time * 6))), lineWidth: 3)
        }
        if game.invulnerable > 0 && Int(game.invulnerable * 10) % 2 == 0 {
            context.fill(Path(ellipseIn: CGRect(x: sx - 18, y: feet - 56, width: 36, height: 58)), with: .color(.white.opacity(0.35)))
        }
    }
}

extension Color {
    /// Rough check used to pick a readable stick-figure colour on dark skies.
    var luminanceIsDark: Bool {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (0.299 * r + 0.587 * g + 0.114 * b) < 0.45
    }
}

#endif

// MARK: - Apple Health sync for the cycle log

/// Reads period, spotting and symptom records from Apple Health and writes this app's own
/// records back. Only samples this app wrote are ever deleted or replaced.
enum HealthSync {
    static let store = HKHealthStore()
    static var available: Bool { HKHealthStore.isHealthDataAvailable() }
    static let flowType = HKCategoryType(.menstrualFlow)
    static let spottingType = HKCategoryType(.intermenstrualBleeding)
    static let symptomTypes: [CycleLog.Symptom: HKCategoryType] = [
        .cramps: HKCategoryType(.abdominalCramps), .headache: HKCategoryType(.headache), .acne: HKCategoryType(.acne),
        .bloating: HKCategoryType(.bloating), .breasts: HKCategoryType(.breastPain), .backPain: HKCategoryType(.lowerBackPain),
        .fatigue: HKCategoryType(.fatigue), .mood: HKCategoryType(.moodChanges), .cravings: HKCategoryType(.appetiteChanges),
        .nausea: HKCategoryType(.nausea), .sleep: HKCategoryType(.sleepChanges),
    ]
    static var allTypes: [HKCategoryType] { [flowType, spottingType] + Array(symptomTypes.values) }

    static func authorize() async throws {
        try await store.requestAuthorization(toShare: Set(allTypes.map { $0 as HKSampleType }),
                                             read: Set(allTypes.map { $0 as HKObjectType }))
    }

    /// Records added to Health since the last read of this type (the first read gets everything).
    private static func samples(_ type: HKCategoryType, since: Date, log: inout CycleLog) async throws -> [HKCategorySample] {
        let key = type.identifier
        let anchor = log.healthAnchors?[key].flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let (added, next): ([HKCategorySample], HKQueryAnchor?) = try await withCheckedThrowingContinuation { cont in
            let query = HKAnchoredObjectQuery(type: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil),
                                              anchor: anchor, limit: HKObjectQueryNoLimit) { _, samples, _, newAnchor, error in
                if let error { cont.resume(throwing: error) } else { cont.resume(returning: ((samples as? [HKCategorySample]) ?? [], newAnchor)) }
            }
            store.execute(query)
        }
        if let next, let data = try? NSKeyedArchiver.archivedData(withRootObject: next, requiringSecureCoding: true) {
            var all = log.healthAnchors ?? [:]
            all[key] = data
            log.healthAnchors = all
        }
        return added
    }

    private static func isOurs(_ sample: HKSample) -> Bool {
        sample.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    private static func put(_ entry: CycleLog.DayLog, into log: inout CycleLog) {
        log.days = ((log.days ?? []).filter { $0.date != entry.date } + [entry]).sorted { $0.date < $1.date }
    }

    /// Adds what Apple Health knows (from other apps and Health itself) to the log.
    /// Returns the log and a short summary of what was added.
    static func importing(into log: CycleLog, now: Date = .now) async throws -> (CycleLog, String) {
        let cal = TurkeyCalendar.cal
        let since = cal.date(byAdding: .year, value: -2, to: now)!
        var log = log
        var addedDays = 0
        // Bleeding days: 1 unspecified, 2 light, 3 medium, 4 heavy, 5 none.
        let flows = try await samples(flowType, since: since, log: &log).filter { !isOurs($0) && (1...4).contains($0.value) }
        var bleeding = Set<Date>()
        for s in flows {
            let d = cal.startOfDay(for: s.startDate)
            bleeding.insert(d)
            var entry = log.day(d) ?? CycleLog.DayLog(date: d)
            if s.value >= 2 && entry.flow == nil {
                entry.flow = CycleLog.Flow(rawValue: s.value - 1)
                put(entry, into: &log)
                addedDays += 1
            }
        }
        // Group bleeding days into periods (a one-day gap still counts as the same period).
        var added = 0
        var run: [Date] = []
        func flush() {
            guard let s = run.first, let e = run.last else { return }
            let overlaps = log.periods.contains { p in
                let ps = cal.startOfDay(for: p.start), pe = cal.startOfDay(for: p.end ?? now)
                return ps <= cal.date(byAdding: .day, value: 2, to: e)! && pe >= cal.date(byAdding: .day, value: -2, to: s)!
            }
            if !overlaps { log.periods.append(.init(start: s, end: e)); added += 1 }
            run = []
        }
        for d in bleeding.sorted() {
            if let last = run.last, (cal.dateComponents([.day], from: last, to: d).day ?? 0) > 2 { flush() }
            run.append(d)
        }
        flush()
        log.periods.sort { $0.start < $1.start }
        // Spotting and symptoms.
        for s in try await samples(spottingType, since: since, log: &log) where !isOurs(s) {
            let d = cal.startOfDay(for: s.startDate)
            var entry = log.day(d) ?? CycleLog.DayLog(date: d)
            if entry.flow == nil {
                entry.flow = .spotting
                put(entry, into: &log)
                addedDays += 1
            }
        }
        for (symptom, type) in symptomTypes {
            // Severity and presence types use 1 for "not present"; appetite uses 1 for "no change".
            for s in try await samples(type, since: since, log: &log) where !isOurs(s) && s.value != 1 {
                let d = cal.startOfDay(for: s.startDate)
                var entry = log.day(d) ?? CycleLog.DayLog(date: d)
                guard !entry.symptoms.contains(symptom) else { continue }
                entry.symptoms.append(symptom)
                put(entry, into: &log)
                addedDays += 1
            }
        }
        let summary = added == 0 && addedDays == 0
            ? "Apple Sağlık’ta yeni kayıt yok."
            : "Apple Sağlık’tan \(added) regl ve \(addedDays) günlük kayıt alındı."
        return (log, summary)
    }

    @MainActor private static var queue: Task<Void, Never>?

    /// Runs pushes one after another, so two quick saves can't interleave their deletes and
    /// writes (which would leave duplicates in Health).
    @MainActor static func enqueue(_ log: CycleLog) {
        let previous = queue
        queue = Task.detached {
            await previous?.value
            await push(log)
        }
    }

    /// Replaces this app's records in Apple Health with the current log (last year only).
    static func push(_ log: CycleLog, now: Date = .now) async {
        let cal = TurkeyCalendar.cal
        let from = cal.date(byAdding: .year, value: -1, to: cal.startOfDay(for: now))!
        let mine = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForSamples(withStart: from, end: nil)])
        let writable = allTypes.filter { store.authorizationStatus(for: $0) == .sharingAuthorized }
        guard !writable.isEmpty else { return }
        for type in writable {
            _ = try? await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int, Error>) in
                store.deleteObjects(of: type, predicate: mine) { _, count, error in
                    if let error { cont.resume(throwing: error) } else { cont.resume(returning: count) }
                }
            }
        }
        var out: [HKCategorySample] = []
        func sample(_ type: HKCategoryType, _ value: Int, _ day: Date, _ meta: [String: Any]? = nil) {
            guard writable.contains(type) else { return }
            out.append(HKCategorySample(type: type, value: value, start: day, end: day, metadata: meta))
        }
        let p = CyclePrediction(log, now: now)
        var periodDays = Set<Date>()
        for period in log.periods {
            let s = cal.startOfDay(for: period.start)
            let e = cal.startOfDay(for: period.end ?? min(now, cal.date(byAdding: .day, value: Int(p.averagePeriod) - 1, to: s)!))
            guard e >= from else { continue }
            var d = s
            while d <= e {
                periodDays.insert(d)
                // Flow: the logged amount, or "unspecified" when only the period dates are known.
                let value = log.day(d)?.flow.map { $0 == .spotting ? 2 : $0.rawValue + 1 } ?? 1
                if d >= from { sample(flowType, value, d, [HKMetadataKeyMenstrualCycleStart: d == s]) }
                d = cal.date(byAdding: .day, value: 1, to: d)!
            }
        }
        for entry in log.days ?? [] where entry.date >= from {
            if entry.flow == .spotting && !periodDays.contains(entry.date) { sample(spottingType, 0, entry.date) }
            for symptom in entry.symptoms {
                if let type = symptomTypes[symptom] { sample(type, 0, entry.date) }
            }
        }
        if !out.isEmpty { try? await store.save(out) }
    }
}

// MARK: - Menstrual cycle

extension CyclePrediction.Level {
    var color: Color {
        switch self {
        case .low: Color(.tertiarySystemFill)
        case .medium: Color.blue.opacity(0.25)
        case .high: Color.blue.opacity(0.5)
        case .peak: Color.blue.opacity(0.85)
        }
    }
    var title: String {
        switch self {
        case .low: "Düşük"
        case .medium: "Orta"
        case .high: "Yüksek"
        case .peak: "En yüksek"
        }
    }
}

enum CycleLock {
    static func unlock() async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return true }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Döngü kayıtlarını görmek için")) ?? false
    }
}

/// Short, light-hearted line for today, different for the person and for a partner.
func cycleLine(_ log: CycleLog, _ p: CyclePrediction, now: Date = .now) -> String {
    let cal = TurkeyCalendar.cal
    let today = cal.startOfDay(for: now)
    // Only a period still going on; one marked over (even today) moves on to the next.
    let inPeriod = p.ongoing(log, now: now) != nil
    let daysToNext = p.nextStarts.first.map { cal.dateComponents([.day], from: today, to: $0).day ?? 99 } ?? 99
    let level = p.fertility(now)
    if log.forPartner {
        if inPeriod { return "Regl dönemi. Sıcak su torbası + sevdiği atıştırmalık = kahramanlık 🦸" }
        if (0...3).contains(daysToNext) { return "Regl yaklaşıyor. Çikolata ve çiçek zamanı 🍫💐" }
        if level == .peak { return "Ovülasyon dönemi: doğurganlık en yüksek seviyede." }
        if level == .high { return "Doğurgan pencere. Enerjisi yüksek olabilir ✨" }
        return "Sakin günler. Bir sürpriz yapmanın tam zamanı 😊"
    } else {
        if inPeriod { return "Regl dönemindesin. Bol su, sıcak su torbası ve kendine iyi bak 🌸" }
        if (0...3).contains(daysToNext) { return "Regl yaklaşıyor. Çantana ped/tampon koymayı unutma 🌸" }
        if level == .peak { return "Doğurganlığın en yüksek olduğu günler." }
        if level == .high { return "Doğurgan penceredesin ✨" }
        return "Döngünün sakin günleri."
    }
}

struct CycleCard: View {
    let log: CycleLog
    let open: () -> Void
    var body: some View {
        let p = CyclePrediction(log)
        let cal = TurkeyCalendar.cal
        HStack(spacing: 12) {
            Text(log.forPartner ? "💞" : "🌸").font(.title2).frame(width: 40, height: 40).background((log.forPartner ? Color.red : Color.pink).opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                if log.faceID {
                    Text(log.forPartner ? "Partnerimin döngüsü" : "Döngüm").font(.headline)
                    Text("Görmek için dokun 🔒").font(.caption).foregroundStyle(.secondary)
                } else if let head = p.headline(log) {
                    Text(head.title).font(.headline)
                    Text(head.sub ?? cycleLine(log, p)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text(log.forPartner ? "Partnerinin döngüsü" : "Döngü takibi").font(.headline)
                    Text("İlk regl tarihini gir").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if log.healthSync == true && !log.forPartner {
                Image(systemName: "heart.fill").font(.caption.bold()).foregroundStyle(.pink)
                    .accessibilityLabel("Apple Sağlık ile eşitleniyor")
            }
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
}

struct CycleScreen: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var log = CycleStore.read()
    @State private var unlocked = false
    @State private var month = Date.now
    @State private var startDate = Date.now
    @State private var asking = false
    @State private var editingPeriod: CycleLog.Period?
    @State private var editingDay: DayPick?
    @State private var healthNote: String?
    @State private var syncing = false
    private let cal = TurkeyCalendar.cal

    struct DayPick: Identifiable { let date: Date; var id: Date { date } }

    private var prediction: CyclePrediction { CyclePrediction(log) }
    private var insights: CycleInsights { CycleInsights(log) }
    private var openPeriod: CycleLog.Period? { log.periods.last { $0.end == nil } }

    var body: some View {
        NavigationStack {
            Group {
                if log.faceID && !unlocked {
                    VStack(spacing: 16) {
                        Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.secondary)
                        Text("Döngü kayıtları kilitli").font(.headline)
                        Button("Kilidi aç") { Task { unlocked = await CycleLock.unlock() } }.buttonStyle(.borderedProminent).tint(.pink)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task { unlocked = await CycleLock.unlock() }
                } else {
                    content.task { if log.healthSync == true && !log.forPartner && HealthSync.available { await importHealth() } }
                }
            }
            .navigationTitle(log.forPartner ? "Partnerimin döngüsü" : "Döngüm").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } } }
        }
    }

    private var content: some View {
        let p = prediction
        let tint = CycleHero.tint(log)
        return List {
            if log.whoChosen != true {
                // Asked up front so nobody logs a partner's cycle as their own.
                Section {
                    Text("Kimin döngüsünü takip ediyorsun?").font(.headline)
                    HStack(spacing: 10) {
                        whoButton("🌸", "Kendim", partner: false)
                        whoButton("💞", "Partnerim", partner: true)
                    }.padding(.vertical, 4)
                } footer: { Text("Sonra buradan değiştirebilirsin.") }
            }
            Section {
                CycleHero(log: log, p: p, insights: insights)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                Picker("Kimin döngüsü", selection: Binding(get: { log.forPartner }, set: { setPartner($0) })) {
                    Text("🌸 Kendim").tag(false)
                    Text("💞 Partnerim").tag(true)
                }.pickerStyle(.segmented).listRowBackground(Color.clear)
            }
            healthSection
            Section {
                if log.predictsPeriods, let next = p.nextStarts.first {
                    let from = cal.date(byAdding: .day, value: -p.window, to: next)!
                    let to = cal.date(byAdding: .day, value: p.window, to: next)!
                    LabeledContent(log.factor == .hormonal ? "Sonraki kanama" : "Sonraki regl") {
                        Text(next, format: .dateTime.day().month(.wide).weekday(.abbreviated)).bold()
                    }
                    LabeledContent("Olası aralık", value: "\(from.formatted(.home.day().month())) – \(to.formatted(.home.day().month()))")
                    LabeledContent("Ortalama regl süresi", value: "\(Int(p.averagePeriod.rounded())) gün")
                    if !log.forPartner, let window = insights.pmsWindow(before: next) {
                        LabeledContent("Olası PMS", value: "\(window.from.formatted(.home.day().month())) – \(window.to.formatted(.home.day().month()))")
                    }
                } else if !log.predictsPeriods {
                    Text("Bu dönemde regl tahmini ve hatırlatmaları duraklatıldı. Kanama olursa yine de kaydedebilirsin.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if log.showsFertility && p.lastStart != nil {
                    let level = p.fertility(.now)
                    LabeledContent("Bugün doğurganlık") {
                        Text(level.title).font(.subheadline.bold()).padding(.horizontal, 10).padding(.vertical, 3)
                            .background(level == .low ? Color(.tertiarySystemFill) : level.color, in: Capsule())
                    }
                    Text(cycleLine(log, p)).font(.subheadline)
                }
            }
            Section {
                if let open = openPeriod {
                    Button {
                        if let i = log.periods.firstIndex(where: { $0.id == open.id }) { log.periods[i].end = .now; save() }
                    } label: {
                        Label(log.forPartner ? "Partnerimin regli bitti (bugün)" : "Regl bitti (bugün)", systemImage: "checkmark.circle.fill")
                            .font(.headline).foregroundStyle(tint)
                    }
                } else {
                    Button { log.periods.append(.init(start: .now)); save() } label: {
                        Label(log.forPartner ? "Partnerimin regli bugün başladı" : "Regl bugün başladı", systemImage: "drop.fill")
                            .font(.headline).foregroundStyle(tint)
                    }
                }
                DisclosureGroup("Başka bir tarih gir", isExpanded: $asking) {
                    DatePicker("Başlangıç", selection: $startDate, in: ...Date.now, displayedComponents: .date)
                    Button("Bu tarihte başladı olarak ekle") {
                        log.periods.append(.init(start: startDate, end: cal.date(byAdding: .day, value: Int(p.averagePeriod) - 1, to: startDate)))
                        log.periods.sort { $0.start < $1.start }
                        save(); asking = false
                    }
                }
            } footer: { Text("Geçmiş regl tarihlerini de girersen tahmin çok daha isabetli olur.") }

            Section {
                monthView(p)
            } header: { Text("Takvim") } footer: { Text("Kanama, belirti ya da not eklemek için bir güne dokun.") }
            .sheet(item: $editingDay) { pick in
                CycleDaySheet(entry: log.day(pick.date) ?? CycleLog.DayLog(date: pick.date)) { edited in
                    log.setDay(edited)
                    save()
                }
            }

            let found = insights
            if !found.deviations.isEmpty {
                Section {
                    ForEach(found.deviations, id: \.self) { d in
                        VStack(alignment: .leading, spacing: 3) {
                            Label(d.title, systemImage: "exclamationmark.triangle.fill").font(.subheadline.bold()).foregroundStyle(.orange)
                            Text(d.detail).font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 2)
                    }
                } header: { Text("Dikkat") } footer: {
                    Text("Bu bir teşhis değil, kayıtlarına dayanan bir gözlem. Devam ederse bir kadın doğum uzmanına danışabilirsin.")
                }
            }
            if !log.forPartner {
                Section {
                    if found.pms.isEmpty {
                        Text("Takvimde günlere belirti ekledikçe, reglden önce tekrarlayan belirtilerini burada göreceksin.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(found.pms, id: \.symptom) { pattern in
                        HStack {
                            Text(pattern.symptom.emoji)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(pattern.symptom.title).font(.subheadline.bold())
                                Text("Genelde reglden \(pattern.lead) gün önce · \(pattern.cycles) döngüde").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Kişisel örüntülerin") } footer: {
                    if !found.pms.isEmpty { Text("Bu dönem yaklaşınca bir gün önceden haber veririm.") }
                }
            }

            Section {
                Picker("Durum", selection: Binding(get: { log.factor }, set: { log.factor = $0; save() })) {
                    Text("Yok").tag(CycleLog.Factor?.none)
                    ForEach(CycleLog.Factor.allCases, id: \.self) { Text($0.title).tag(CycleLog.Factor?.some($0)) }
                }
            } header: { Text("Durum") } footer: {
                Text("Hamilelik ve emzirmede regl tahmini durur. Hormonal doğum kontrolünde doğurganlık gösterilmez. Durum seçiliyken uyarılar kapalıdır.")
            }

            if p.cycleCount > 0 {
                Section("Özet") {
                    LabeledContent("Ortalama döngü", value: "\(Int(p.averageCycle.rounded())) gün")
                    LabeledContent("Ortalama regl süresi", value: "\(Int(p.averagePeriod.rounded())) gün")
                    LabeledContent("Düzen", value: p.regular ? "Düzenli" : (p.cycleCount < 3 ? "Daha fazla kayıt lazım" : "Düzensiz (±\(Int(p.spread.rounded())) gün)"))
                    LabeledContent("Kayıtlı döngü", value: "\(p.cycleCount)")
                }
            }

            Section("Geçmiş") {
                ForEach(log.periods.reversed()) { per in
                    Button { editingPeriod = per } label: {
                        HStack {
                            Text(per.start, format: .dateTime.day().month(.wide).year())
                            Spacer()
                            if let end = per.end {
                                Text("\((cal.dateComponents([.day], from: cal.startOfDay(for: per.start), to: cal.startOfDay(for: end)).day ?? 0) + 1) gün")
                                    .foregroundStyle(.secondary)
                            } else { Text("devam ediyor").foregroundStyle(.pink) }
                        }.foregroundStyle(.primary)
                    }
                }
                .onDelete { offsets in
                    let ids = offsets.map { Array(log.periods.reversed())[$0].id }
                    log.periods.removeAll { ids.contains($0.id) }
                    save()
                }
                if log.periods.isEmpty { Text("Henüz kayıt yok.").foregroundStyle(.secondary) }
            }
            .sheet(item: $editingPeriod) { per in
                PeriodEditor(period: per) { edited in
                    if let i = log.periods.firstIndex(where: { $0.id == edited.id }) { log.periods[i] = edited }
                    log.periods.sort { $0.start < $1.start }
                    save()
                } delete: {
                    log.periods.removeAll { $0.id == per.id }
                    save()
                }
            }

            Section {
                Text("Bu bölüm geçmiş kayıtlara dayanan bir tahmindir; tıbbi tavsiye değildir ve doğum kontrolü yöntemi olarak kullanılmamalıdır. Döngü düzensizse ya da bir sorun fark edersen hekimine danış.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Nasıl hesaplanır: Sonraki regl, kayıtlı döngülerinin uzunluğuna göre bulunur. Yumurtlama, sonraki reglden 14 gün önce varsayılır; gerçekte kişiden kişiye değişir.")
                    .font(.footnote).foregroundStyle(.secondary)
                Link("Kaynak: NHS, âdet döngüsü ve doğurganlık (İngilizce)",
                     destination: URL(string: "https://www.nhs.uk/conditions/periods/fertility-in-the-menstrual-cycle/")!)
                    .font(.footnote)
            }
        }
    }

    private func monthView(_ p: CyclePrediction) -> some View {
        let first = cal.dateInterval(of: .month, for: month)!.start
        let padding = (cal.component(.weekday, from: first) + 5) % 7
        let count = cal.range(of: .day, in: .month, for: first)!.count
        return VStack(spacing: 8) {
            HStack {
                Button { month = cal.date(byAdding: .month, value: -1, to: month)! } label: { Image(systemName: "chevron.left") }
                Spacer()
                Text(month, format: .dateTime.month(.wide).year()).font(.headline)
                Spacer()
                Button { month = cal.date(byAdding: .month, value: 1, to: month)! } label: { Image(systemName: "chevron.right") }
            }.buttonStyle(.borderless)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                ForEach(["Pt", "Sa", "Ça", "Pe", "Cu", "Ct", "Pz"], id: \.self) { Text($0).font(.caption2.bold()).foregroundStyle(.secondary) }
                ForEach((0..<padding).map { -1 - $0 }, id: \.self) { _ in Color.clear.frame(height: 34) }
                ForEach(Array(0..<count), id: \.self) { i in
                    let day = cal.date(byAdding: .day, value: i, to: first)!
                    let logged = loggedPeriod(day, p)
                    let predicted = !logged && (p.isPredictedPeriod(day) || restOfOpenPeriod(day, p))
                    let level = log.showsFertility ? p.fertility(day) : .low
                    let ovulation = log.showsFertility && (p.nextStarts.contains { cal.isDate(p.ovulation(before: $0), inSameDayAs: day) }
                        || (p.lastStart.map { cal.isDate(p.ovulation(before: cal.date(byAdding: .day, value: Int(p.averageCycle.rounded()), to: $0)!), inSameDayAs: day) } ?? false))
                    let entry = log.day(day)
                    Button { if day <= .now { editingDay = DayPick(date: cal.startOfDay(for: day)) } } label: {
                        ZStack {
                            Circle().fill(logged ? CycleHero.tint(log) : (predicted && log.predictsPeriods ? CycleHero.tint(log).opacity(0.3) : (level == .low ? Color.clear : level.color)))
                            if entry?.flow == .spotting && !logged { Circle().stroke(CycleHero.tint(log), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])) }
                            Text("\(i + 1)").font(.subheadline.monospacedDigit())
                                .foregroundStyle(logged ? Color.white : Color.primary)
                            if ovulation { Circle().fill(Color.blue).frame(width: 6, height: 6).offset(y: 13) }
                            if !(entry?.symptoms.isEmpty ?? true) || !(entry?.note.isEmpty ?? true) {
                                Circle().fill(Color.orange).frame(width: 6, height: 6).offset(x: 11, y: -11)
                            }
                            if cal.isDateInToday(day) { Circle().stroke(Color.primary, lineWidth: 1.5) }
                        }.frame(height: 34).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    legend(CycleHero.tint(log), "Regl"); legend(CycleHero.tint(log).opacity(0.3), "Tahmin"); legend(Color.orange, "Not")
                }
                if log.showsFertility {
                    HStack(spacing: 8) {
                        Text("Doğurganlık:")
                        legend(CyclePrediction.Level.medium.color, "Orta")
                        legend(CyclePrediction.Level.high.color, "Yüksek")
                        legend(CyclePrediction.Level.peak.color, "En yüksek")
                        HStack(spacing: 3) { Circle().fill(Color.blue).frame(width: 6, height: 6); Text("Yumurtlama") }
                    }.lineLimit(1).minimumScaleFactor(0.7)
                }
            }.font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 3) { Circle().fill(color).frame(width: 9, height: 9); Text(text) }
    }

    /// Apple Health (HealthKit) near the top of the screen, always shown, so it is clear what is
    /// shared with Health and from where it is turned on or off.
    @ViewBuilder private var healthSection: some View {
        Section {
            HealthKitBadge(on: log.healthSync == true && !log.forPartner)
            if !HealthSync.available {
                Text("Apple Sağlık bu cihazda kullanılamıyor.").font(.footnote).foregroundStyle(.secondary)
            } else if log.forPartner {
                Text("Partnerinin döngüsü senin Apple Sağlık kayıtlarına yazılmaz; eşitleme yalnızca “Kendim” seçiliyken açılabilir.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Toggle(isOn: Binding(get: { log.healthSync ?? false }, set: { on in Task { await setHealth(on) } })) {
                    Label("Apple Sağlık ile eşitle", systemImage: "heart.fill")
                }.tint(.pink).disabled(syncing)
                if syncing { ProgressView() }
                if let healthNote { Text(healthNote).font(.footnote).foregroundStyle(.secondary) }
            }
        } header: { Text("Apple Sağlık (HealthKit)") } footer: {
            Text("Açıkken Sağlık’taki regl, lekelenme ve belirti kayıtların buraya gelir; burada girdiklerin Sağlık’a yazılır. Veriler telefonundan çıkmaz, reklam ya da başka bir amaçla kullanılmaz.")
        }
    }

    /// Days still to come of a period that is going on, up to the average length.
    private func restOfOpenPeriod(_ day: Date, _ p: CyclePrediction) -> Bool {
        guard let open = openPeriod else { return false }
        let d = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: Int(p.averagePeriod.rounded()) - 1, to: cal.startOfDay(for: open.start))!
        return d > cal.startOfDay(for: .now) && d <= end
    }

    private func loggedPeriod(_ day: Date, _ p: CyclePrediction) -> Bool {
        let d = cal.startOfDay(for: day)
        return log.periods.contains { per in
            let s = cal.startOfDay(for: per.start)
            let e = per.end.map { cal.startOfDay(for: $0) } ?? min(cal.startOfDay(for: .now), cal.date(byAdding: .day, value: Int(p.averagePeriod) - 1, to: s)!)
            return d >= s && d <= e
        }
    }

    private func save() {
        try? CycleStore.write(log)
        WidgetCenter.shared.reloadTimelines(ofKind: "cycle")
        board.refresh()
        if !log.periods.isEmpty { board.askForAlerts() }
        if log.healthSync == true && !log.forPartner { HealthSync.enqueue(log) }
    }

    private func whoButton(_ emoji: String, _ title: String, partner: Bool) -> some View {
        Button { setPartner(partner) } label: {
            VStack(spacing: 6) {
                Text(emoji).font(.system(size: 36))
                Text(title).font(.headline).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .background((partner ? Color.red : Color.pink).opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain)
    }

    /// Own cycle or a partner's. A partner's cycle must not sit in your own Apple Health.
    private func setPartner(_ partner: Bool) {
        log.forPartner = partner
        log.whoChosen = true
        if partner && log.healthSync == true {
            log.healthSync = false
            healthNote = nil
            HealthSync.enqueue(CycleLog())
        }
        save()
    }

    /// Turning sync on asks for permission, brings in Health's history and writes ours back.
    private func setHealth(_ on: Bool) async {
        guard on else { log.healthSync = false; save(); healthNote = nil; return }
        syncing = true
        defer { syncing = false }
        do {
            try await HealthSync.authorize()
            log.healthSync = true
            await importHealth()
        } catch { healthNote = "Apple Sağlık’a bağlanılamadı. " + error.localizedDescription }
    }

    private func importHealth() async {
        do {
            let (merged, summary) = try await HealthSync.importing(into: log)
            log = merged
            healthNote = summary
        } catch { healthNote = "Apple Sağlık okunamadı. " + error.localizedDescription }
        save()
    }
}

/// Bleeding, symptoms and a note for one day.
struct CycleDaySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var entry: CycleLog.DayLog
    let save: (CycleLog.DayLog) -> Void

    init(entry: CycleLog.DayLog, save: @escaping (CycleLog.DayLog) -> Void) {
        _entry = State(initialValue: entry)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Kanama") {
                    Picker("Kanama", selection: $entry.flow) {
                        Text("Yok").tag(CycleLog.Flow?.none)
                        ForEach(CycleLog.Flow.allCases, id: \.self) { Text($0.title).tag(CycleLog.Flow?.some($0)) }
                    }.pickerStyle(.segmented)
                }
                Section("Belirtiler") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(CycleLog.Symptom.allCases, id: \.self) { s in
                            let on = entry.symptoms.contains(s)
                            Button {
                                if on { entry.symptoms.removeAll { $0 == s } } else { entry.symptoms.append(s) }
                            } label: {
                                HStack(spacing: 6) {
                                    Text(s.emoji)
                                    Text(s.title).font(.footnote.bold()).lineLimit(1).minimumScaleFactor(0.8)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 9)
                                .foregroundStyle(on ? Color.white : Color.primary)
                                .background(on ? Color.pink : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical, 4)
                }
                Section("Not") {
                    TextField("Bugün nasılsın?", text: $entry.note, axis: .vertical)
                }
            }
            .navigationTitle(entry.date.formatted(.home.day().month(.wide).weekday(.wide)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Kaydet") { save(entry); dismiss() } }
            }
        }
    }
}

/// Changes the dates of one logged period.
struct PeriodEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var period: CycleLog.Period
    @State private var ended: Bool
    @State private var end: Date
    let save: (CycleLog.Period) -> Void
    let delete: () -> Void

    init(period: CycleLog.Period, save: @escaping (CycleLog.Period) -> Void, delete: @escaping () -> Void) {
        _period = State(initialValue: period)
        _ended = State(initialValue: period.end != nil)
        _end = State(initialValue: period.end ?? .now)
        self.save = save
        self.delete = delete
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Başladı", selection: $period.start, in: ...Date.now, displayedComponents: .date)
                Toggle("Bitti", isOn: $ended)
                if ended {
                    DatePicker("Bitti", selection: $end, in: period.start...max(period.start, .now), displayedComponents: .date)
                }
                Section {
                    Button("Kaydı sil", role: .destructive) { delete(); dismiss() }
                }
            }
            .navigationTitle("Regl kaydı").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        period.end = ended ? max(end, period.start) : nil
                        save(period); dismiss()
                    }
                }
            }
        }
    }
}

/// The Apple Health mark used wherever the app works with HealthKit.
struct HealthKitBadge: View {
    var on: Bool
    var body: some View {
        HStack(spacing: 12) {
            // A plain heart symbol: Apple's guidelines don't allow imitating the Health app icon.
            Image(systemName: "heart.text.square").font(.system(size: 26)).foregroundStyle(.pink)
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("Apple Sağlık ile eşitlenir").font(.subheadline.bold())
                Text(on ? "Eşitleme açık · regl ve belirti kayıtları" : "Regl ve belirti kayıtlarını Sağlık ile eşitleyebilir")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct CycleSettings: View {
    @EnvironmentObject private var board: Board
    @State private var log = CycleStore.read()
    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { log.enabled }, set: { log.enabled = $0; save() })) {
                Label("Regl takibi", systemImage: "drop.fill")
            }.tint(.pink)
            HealthKitBadge(on: log.healthSync == true && !log.forPartner)
            if log.enabled {
                Picker("Kimin için", selection: Binding(get: { log.forPartner }, set: { partner in
                    log.forPartner = partner
                    log.whoChosen = true
                    // A partner's cycle must not sit in your own Apple Health: remove what this app wrote there.
                    if partner && log.healthSync == true {
                        log.healthSync = false
                        HealthSync.enqueue(CycleLog())
                    }
                    save()
                })) {
                    Text("Kendim").tag(false)
                    Text("Partnerim").tag(true)
                }.pickerStyle(.segmented)
                Toggle(isOn: Binding(get: { log.faceID }, set: { log.faceID = $0; save() })) {
                    Label("Face ID ile kilitle", systemImage: "faceid")
                }
            }
        } header: { Text("Regl takibi") } footer: {
            Text(log.forPartner
                 ? "Partnerinin döngüsünü gir; reglinin ne zaman beklendiğini, çikolata ve çiçek alma zamanını ve destek olabileceğin günleri söyleyeyim."
                 : "Regl tarihlerini gir; sonrakileri, doğurgan günleri ve olası aralığı tahmin edeyim. Erkekler de kullanabilir: “Partnerim” seç, çikolata zamanını hatırlatayım 🍫💐 Döngü ekranının üstünden Apple Sağlık ile eşitleyebilirsin. Veriler yalnızca bu telefonda durur.")
        }
    }
    private func save() { try? CycleStore.write(log); board.cycleChanged() }
}

// MARK: - Exit check (anahtar, cüzdan, telefon)

struct ExitSheet: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var check = ExitStore.read()
    @State private var newItem = ""
    @State private var pickingPlace = false
    @StateObject private var location = LocationGrabber()
    private let weekOrder = [2, 3, 4, 5, 6, 7, 1]

    /// Leaving a place can only be noticed with location access; say so instead of failing silently.
    @ViewBuilder private var locationWarning: some View {
        if check.enabled, check.place == nil, !check.timeOn {
            Section { Label("Sorabilmem için bir konum seç ya da saat belirle.", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange) }
        }
        if check.enabled, check.place != nil, location.status != .authorizedWhenInUse, location.status != .authorizedAlways {
            Section {
                Label(location.status == .notDetermined ? "Konum izni gerekiyor" : "Konum izni kapalı, evden çıkınca soramam",
                      systemImage: "location.slash.fill").foregroundStyle(.orange)
                if location.status == .notDetermined {
                    Button("Konum iznini ver") { location.ask() }
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Ayarlar’da “Uygulamayı Kullanırken”i seç", destination: url)
                }
            }
        }
    }
    private let letters = [1: "P", 2: "P", 3: "S", 4: "Ç", 5: "P", 6: "C", 7: "C"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(check.items, id: \.self) { item in
                        Button {
                            if item != ExitCheck.phone { check.toggle(item); save() }
                        } label: {
                            HStack {
                                Image(systemName: check.isChecked(item) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3).foregroundStyle(check.isChecked(item) ? accent : .secondary)
                                Text(ExitCheck.label(item)).foregroundStyle(.primary)
                            }
                        }
                    }
                    .onDelete { offsets in check.items.remove(atOffsets: offsets); save() }
                    HStack {
                        TextField("Ekle (ör. Kulaklık, Şarj aleti)", text: $newItem).onSubmit(add)
                        Button(action: add) { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(accent) }
                            .buttonStyle(.borderless).disabled(newItem.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: { Text("Yanında mı?") } footer: { Text("İşaretler her gün sıfırlanır. Silmek için sola kaydır.") }

                Section {
                    Toggle("Ceplerini yokla", isOn: Binding(get: { check.enabled }, set: { check.enabled = $0; save() })).tint(accent)
                    Button { pickingPlace = true } label: {
                        HStack {
                            Label(check.place?.name ?? "Konum seç (ör. Ev)", systemImage: "house.fill")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if check.place != nil {
                        Picker("Ne kadar uzaklaşınca", selection: Binding(get: { check.radius }, set: { check.radius = $0; save() })) {
                            Text("100 m").tag(100.0)
                            Text("150 m").tag(150.0)
                            Text("300 m").tag(300.0)
                        }.pickerStyle(.segmented)
                        Button("Konumu kaldır", role: .destructive) { check.place = nil; check.homeOffered = true; save() }
                    }
                } header: { Text("Ayrılınca sor") } footer: {
                    Text("iOS konumu tasarruflu izlediği için bildirim genelde çemberden çıktıktan 1–3 dakika sonra gelir. Küçük çember daha erken haber verir ama ara sıra kaçırabilir.")
                }
                locationWarning

                Section {
                    Toggle("Belli saatte de sor", isOn: Binding(get: { check.timeOn }, set: { check.timeOn = $0; if $0 { check.enabled = true }; save() })).tint(accent)
                    if check.timeOn {
                        DatePicker("Saat", selection: Binding(
                            get: { TurkeyCalendar.cal.date(bySettingHour: check.hour, minute: check.minute, second: 0, of: .now) ?? .now },
                            set: { d in
                                let p = TurkeyCalendar.cal.dateComponents([.hour, .minute], from: d)
                                check.hour = p.hour ?? 8; check.minute = p.minute ?? 0; save()
                            }), displayedComponents: .hourAndMinute)
                        HStack(spacing: 6) {
                            ForEach(weekOrder, id: \.self) { day in
                                let on = check.days.contains(day)
                                Button {
                                    if on { check.days.removeAll { $0 == day } } else { check.days.append(day) }
                                    save()
                                } label: {
                                    Text(letters[day]!).font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 36)
                                        .foregroundStyle(on ? Color.black : Color.primary)
                                        .background(on ? accent : Color(.tertiarySystemFill), in: Circle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                } header: { Text("Saatle sor") } footer: { Text("Konum gecikse bile kapıdan çıkmadan hatırlatır.") }
            }
            .navigationTitle("Ceplerini yokla").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tamam") { dismiss() } } }
            .sheet(isPresented: $pickingPlace) {
                PlacePicker { place in check.place = place; check.enabled = true; save() }
            }
            .onAppear {
                // Home is the default place when one is saved.
                // Offered once only, so removing it sticks.
                if check.place == nil, check.homeOffered != true, let home = SavedPlaces.all().first(where: { $0.name.lowercased(with: Locale(identifier: "tr_TR")) == "ev" }) {
                    check.place = home
                    check.homeOffered = true
                    save()
                }
            }
        }
    }

    private func add() {
        let text = newItem.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !check.items.contains(text) else { return }
        check.items.append(text); newItem = ""; save()
    }

    private func save() {
        do {
            try ExitStore.write(check); board.refresh()
            if check.enabled, check.place != nil || check.timeOn { board.askForAlerts() }
        } catch { board.message = "Kaydedilemedi. " + error.localizedDescription }
    }
}

// MARK: - YGWB engine

/// Runs one workout or study session: the card in Notification Center, the cooldown button and
/// the alarms when a rest or a study block ends.
@MainActor
final class Gym: ObservableObject {
    static let shared = Gym()

    enum Sound: String, CaseIterable {
        case alarm, gong, beep, horn, vibrate
        var title: String {
            switch self { case .alarm: "Alarm"; case .gong: "Gong"; case .beep: "Bip bip"; case .horn: "Korna (zart zurt)"; case .vibrate: "Sadece titreşim" }
        }
        var file: String? {
            switch self { case .alarm: nil; case .gong: "gong.wav"; case .beep: "bip.wav"; case .horn: "korna.wav"; case .vibrate: "sessiz.wav" }
        }
    }

    struct Session: Codable, Equatable {
        var sport: Bool
        var started = Date()
        var resting = false
        /// Sport: when the current set started. Study: when the current work block started.
        var phaseStart = Date()
        var restEnd: Date?
        var workEnd: Date?
        var exercises: [Exercise] = []
        var index = 0
        var set = 1
        var defaultRest = 90
        var work = 50
        var rest = 10
        var round = 1
        var alarms: [UUID] = []
        var setsDone: Int? = nil
        /// Its card made it to Notification Center (so a missing card means it was swiped away).
        var carded: Bool? = nil
    }

    @Published private(set) var session: Session? {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(session), forKey: "ygwb.session") }
    }
    @Published var sound: Sound = Sound(rawValue: UserDefaults.standard.string(forKey: "ygwb.sound") ?? "") ?? .alarm {
        didSet { UserDefaults.standard.set(sound.rawValue, forKey: "ygwb.sound") }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: "ygwb.session") {
            session = try? JSONDecoder().decode(Session.self, from: data)
        }
    }

    var current: Exercise? {
        guard let s = session, s.sport, s.exercises.indices.contains(s.index) else { return nil }
        return s.exercises[s.index]
    }

    // MARK: Actions

    func startSport(_ exercises: [Exercise], defaultRest: Int) async {
        await clearAlarms()
        session = Session(sport: true, exercises: exercises, defaultRest: defaultRest)
        await syncCard()
    }

    func startStudy(work: Int, rest: Int) async {
        await clearAlarms()
        let now = Date()
        session = Session(sport: false, phaseStart: now, workEnd: now.addingTimeInterval(Double(work * 60)), work: work, rest: rest)
        await syncCard()   // the card first; the alarm may take a moment
        if let end = session?.workEnd {
            await ring(at: end, title: "📚 Çalışma bitti", body: "Mola için COOLDOWN’a bas. Basmazsan sayaç devam eder.", then: nil)
        }
        await syncCard()
    }

    private var queue: Task<Void, Never>?

    /// Card and alarm buttons run one after another: a tap while the previous one is still
    /// scheduling its alarm waits instead of interleaving with it (that could leave the session
    /// half-changed and the button seemingly dead).
    func perform(_ action: String) async {
        let previous = queue
        let task = Task { @MainActor in
            await previous?.value
            reconcile()
            switch action {
            case "cooldown": await cooldown()
            case "work": await work()
            case "finish": await finish()
            default: break
            }
            // Always redraw the card. When the rest had already run out (its alarm was stopped,
            // or BAŞLA was tapped late), reconcile() has ended it and work() has nothing left to
            // do; without this the card stayed on "Mola · BAŞLA" and every tap did nothing.
            await syncCard()
        }
        queue = task
        await task.value
    }

    /// Starts the rest. In sport it also counts the set as done.
    func cooldown() async {
        guard var s = session, !s.resting else { return }
        await clearAlarms()
        s = session ?? s
        let now = Date()
        if s.sport {
            s.setsDone = (s.setsDone ?? 0) + 1
            let restSeconds = s.exercises.indices.contains(s.index) ? s.exercises[s.index].rest : s.defaultRest
            if s.exercises.indices.contains(s.index) {
                if s.set < s.exercises[s.index].sets { s.set += 1 } else { s.index += 1; s.set = 1 }
                if s.index >= s.exercises.count { session = s; await finish(); return }
            } else { s.set += 1 }
            s.resting = true
            s.restEnd = now.addingTimeInterval(Double(restSeconds))
            session = s
            await syncCard()   // the card first; the alarm may take a moment
            let next = current.map { "\($0.name) · Set \(s.set)/\($0.sets)" } ?? "Set \(s.set)"
            await ring(at: s.restEnd!, title: "💪 Mola bitti", body: "Sıradaki: " + next, then: "work")
        } else {
            s.resting = true
            s.restEnd = now.addingTimeInterval(Double(s.rest * 60))
            s.workEnd = s.restEnd!.addingTimeInterval(Double(s.work * 60))
            session = s
            await syncCard()
            await ring(at: s.restEnd!, title: "📚 Mola bitti", body: "Çalışmaya dön, \(s.work) dk başladı.", then: "work")
            await ring(at: s.workEnd!, title: "📚 Çalışma bitti", body: "Mola için COOLDOWN’a bas.", then: nil)
        }
        await syncCard()
    }

    /// Ends the rest (early, or when its alarm is stopped).
    func work() async {
        guard session?.resting == true else { return }
        let now = Date()
        let early = now < (session?.restEnd ?? now)
        // Rest cut short: its alarm (and, in study, the next block's alarm) must not ring.
        if early { await clearAlarms() }
        guard var s = session else { return }
        s.resting = false
        s.phaseStart = early ? now : (s.restEnd ?? now)
        s.restEnd = nil
        if !s.sport {
            s.round += 1
            if early { s.workEnd = now.addingTimeInterval(Double(s.work * 60)) }
        }
        session = s
        await syncCard()
        if early && !s.sport, let end = s.workEnd {
            await ring(at: end, title: "📚 Çalışma bitti", body: "Mola için COOLDOWN’a bas.", then: nil)
        }
        await syncCard()
    }

    func finish() async {
        if let s = session {
            let minutes = Int(Date().timeIntervalSince(s.started) / 60)
            if minutes >= 1 { record(Record(date: s.started, sport: s.sport, minutes: minutes, sets: s.setsDone ?? 0)) }
        }
        await clearAlarms()
        session = nil
        for card in Activity<GymCard>.activities { await card.end(nil, dismissalPolicy: .immediate) }
    }

    // MARK: History

    struct Record: Codable, Equatable {
        var date: Date
        var sport: Bool
        var minutes: Int
        var sets: Int
    }

    @Published private(set) var history: [Record] = {
        guard let data = UserDefaults.standard.data(forKey: "ygwb.history") else { return [] }
        return (try? JSONDecoder().decode([Record].self, from: data)) ?? []
    }()

    private func record(_ r: Record) {
        history = Array((history + [r]).suffix(300))
        UserDefaults.standard.set(try? JSONEncoder().encode(history), forKey: "ygwb.history")
    }

    /// "Bu hafta: 4 antrenman (62 set) · 3 sa 20 dk ders" for the week starting Monday.
    var weekSummary: String? {
        let cal = TurkeyCalendar.cal
        guard let weekStart = cal.dateInterval(of: .weekOfYear, for: .now)?.start else { return nil }
        let week = history.filter { $0.date >= weekStart }
        guard !week.isEmpty else { return nil }
        let workouts = week.filter(\.sport)
        let study = week.filter { !$0.sport }.map(\.minutes).reduce(0, +)
        var parts: [String] = []
        if !workouts.isEmpty {
            let sets = workouts.map(\.sets).reduce(0, +)
            parts.append("\(workouts.count) antrenman" + (sets > 0 ? " (\(sets) set)" : ""))
        }
        if study > 0 { parts.append((study >= 60 ? "\(study / 60) sa \(study % 60) dk" : "\(study) dk") + " ders") }
        return "Bu hafta: " + parts.joined(separator: " · ")
    }

    /// Catches up after time passed with the app closed (a rest that already ended).
    func reconcile() {
        guard var s = session, s.resting, let end = s.restEnd, end <= Date() else { return }
        s.resting = false
        s.phaseStart = end
        s.restEnd = nil
        if !s.sport { s.round += 1 }
        session = s
    }

    func refresh() async {
        reconcile()
        await syncCard()
    }

    // MARK: Card and alarms

    /// What the card (and the home screen strip) shows for the running session.
    var cardState: GymCard.ContentState? {
        guard let s = session else { return nil }
        if s.sport {
            let ex = current
            let title = ex.map { "\($0.name) · Set \(s.set)/\($0.sets)" } ?? "Set \(s.set)"
            let nextName = s.exercises.indices.contains(s.index + 1) ? "Sonra: " + s.exercises[s.index + 1].name : "Son hareket"
            let detail = s.resting ? "Mola · \(nextName)" : (ex.map { [$0.reps.isEmpty ? nil : $0.reps + " tekrar", nextName].compactMap { $0 }.joined(separator: " · ") } ?? "Set bitince COOLDOWN")
            return .init(title: title, detail: detail, resting: s.resting, anchor: s.resting ? (s.restEnd ?? .now) : s.phaseStart, sport: true)
        }
        let over = !s.resting && (s.workEnd ?? .distantFuture) < .now
        return .init(title: s.resting ? "Mola · \(s.round). tur bitti" : "Ders · \(s.round). tur",
                     detail: s.resting ? "\(s.rest) dk dinlen" : (over ? "Süre doldu, fazla çalışıyorsun 🔥" : "\(s.work) dk çalış · \(s.rest) dk mola"),
                     resting: s.resting, anchor: s.resting ? (s.restEnd ?? .now) : (s.workEnd ?? .now), sport: false)
    }

    /// The YGWB card sits above the day card in Notification Center.
    static let relevance: Double = 100

    private func syncCard() async {
        guard let s = session, let state = cardState else {
            for card in Activity<GymCard>.activities { await card.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let content = ActivityContent(state: state, staleDate: nil, relevanceScore: Self.relevance)
        // One YGWB card only: this session's live card. Anything else is left over and closed.
        let cards = Activity<GymCard>.activities
        let mine = cards.first { abs($0.attributes.started.timeIntervalSince(s.started)) < 1 && ($0.activityState == .active || $0.activityState == .stale) }
        for other in cards where other.id != mine?.id { await other.end(nil, dismissalPolicy: .immediate) }
        if let card = mine {
            if card.content.state != state || card.content.relevanceScore != Self.relevance { await card.update(content) }
            watch(card)
        } else if s.carded == true {
            // This session's card was swiped away in Notification Center: that ends the session
            // (no more alarms, no jumping on to the cooldown).
            await finish()
        } else if ActivityAuthorizationInfo().areActivitiesEnabled,
                  let card = try? Activity.request(attributes: GymCard(started: s.started), content: content, pushType: nil) {
            session?.carded = true
            watch(card)
        }
    }

    private var watcher: (id: String, task: Task<Void, Never>)?

    /// Notices the card being swiped away while the app is still alive, and stops the session.
    private func watch(_ card: Activity<GymCard>) {
        guard watcher?.id != card.id else { return }
        watcher?.task.cancel()
        let started = card.attributes.started
        watcher = (card.id, Task { [weak self] in
            for await state in card.activityStateUpdates where state == .dismissed {
                guard let self, let now = self.session, abs(now.started.timeIntervalSince(started)) < 1 else { return }
                await self.finish()
                return
            }
        })
    }

    /// A real alarm (rings in silent mode too) on iOS 26; otherwise, or for vibration only, a notification.
    private func ring(at date: Date, title: String, body: String, then action: String?) async {
        // A session ended meanwhile (finished, or its card swiped away) gets no alarm.
        guard date > .now, session != nil else { return }
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *), sound != .vibrate {
            let manager = AlarmManager.shared
            // Ask for alarm permission only with the app in front: from a card button in the
            // background the question can't be shown and would hold everything up.
            if manager.authorizationState == .notDetermined, UIApplication.shared.applicationState == .active {
                _ = try? await manager.requestAuthorization()
            }
            if manager.authorizationState == .authorized {
                let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title),
                                                    stopButton: AlarmButton(text: "Tamam", textColor: .black, systemImageName: "checkmark"))
                let attributes = AlarmAttributes<GymMeta>(presentation: AlarmPresentation(alert: alert), metadata: GymMeta(), tintColor: accent)
                var alertSound = AlertConfiguration.AlertSound.default
                if let file = sound.file { alertSound = .named(file) }
                var stop: (any LiveActivityIntent)?
                if let action { stop = GymIntent(action) }
                let configuration = AlarmManager.AlarmConfiguration<GymMeta>(
                    countdownDuration: nil, schedule: .fixed(date), attributes: attributes,
                    stopIntent: stop, sound: alertSound)
                let id = UUID()
                if (try? await manager.schedule(id: id, configuration: configuration)) != nil {
                    session?.alarms.append(id)
                    return
                }
            }
        }
        #endif
        if UIApplication.shared.applicationState == .active {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = sound.file.map { UNNotificationSound(named: UNNotificationSoundName($0)) } ?? .default
        content.userInfo = ["ygwb": true]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ygwb|\(Int(date.timeIntervalSince1970))", content: content, trigger: trigger))
    }

    private func clearAlarms() async {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            for id in session?.alarms ?? [] { try? AlarmManager.shared.cancel(id: id) }
        }
        #endif
        session?.alarms = []
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix("ygwb|") })
    }
}

// MARK: - YGWB screen

struct GymSheet: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var gym = Gym.shared
    @AppStorage("ygwb.sport") private var sportMode = true
    @AppStorage("ygwb.program") private var programText = ""
    @AppStorage("ygwb.defaultRest") private var defaultRest = 90
    @AppStorage("ygwb.work") private var work = 50
    @AppStorage("ygwb.rest") private var rest = 10
    @State private var exercises: [Exercise] = []

    var body: some View {
        NavigationStack {
            Form {
                if let s = gym.session { running(s) } else { setup }
                Section {
                    Picker("Alarm sesi", selection: $gym.sound) {
                        ForEach(Gym.Sound.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text(gym.sound == .vibrate ? "Titreşim modunda süre bitince sessiz bir bildirim gelir; telefon titrer."
                         : (Wake.ringsInSilent ? "Süre bitince gerçek alarm çalar, telefon sessizdeyken bile." : "Süre bitince sesli bildirim gelir. Telefon sessizdeyken de çalması için iOS 26 gerekir."))
                }
            }
            .navigationTitle("YGWB").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Kapat") { dismiss() } } }
            .task { await gym.refresh() }
            .onAppear { exercises = WorkoutText.parse(programText, defaultRest: defaultRest) }
        }
    }

    // MARK: Setup

    @ViewBuilder private var setup: some View {
        Section {
            Picker("Mod", selection: $sportMode) {
                Text("🏋️ Spor").tag(true)
                Text("📚 Ders").tag(false)
            }.pickerStyle(.segmented)
        } footer: { Text(gym.weekSummary.map { $0 + " 💅" } ?? "YGWB 💅") }
        if sportMode {
            Section {
                TextField("Programını yapıştır ya da yaz\nör. Bench press 4x10 90 sn", text: $programText, axis: .vertical)
                    .lineLimit(3...8)
                    .onChange(of: programText) { _, text in exercises = WorkoutText.parse(text, defaultRest: defaultRest) }
                PasteButton(payloadType: String.self) { strings in
                    programText = strings.joined(separator: "\n")
                }
            } header: { Text("Program") } footer: { Text("Her satır bir hareket. “4x10”, “90 sn”, “1.5 dk” gibi yazılanları ayırırım. Program boşsa setleri sen sayarsın.") }
            Section("Varsayılan mola") {
                restChips(selection: defaultRest) { defaultRest = $0; exercises = WorkoutText.parse(programText, defaultRest: $0) }
                Stepper("Elle: \(WorkoutText.restTitle(defaultRest))", value: $defaultRest, in: 10...600, step: 15)
            }
            if !exercises.isEmpty {
                Section("Hareketler") {
                    ForEach($exercises) { $ex in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(ex.name).font(.headline)
                            HStack {
                                Stepper("\(ex.sets) set\(ex.reps.isEmpty ? "" : " × " + ex.reps)", value: $ex.sets, in: 1...20)
                            }
                            Menu {
                                ForEach(WorkoutText.restChoices, id: \.self) { sec in Button(WorkoutText.restTitle(sec)) { ex.rest = sec } }
                            } label: { Label("Mola: \(WorkoutText.restTitle(ex.rest))", systemImage: "timer") }.font(.subheadline)
                        }
                    }
                    .onDelete { exercises.remove(atOffsets: $0) }
                }
            }
            Section {
                bigButton("Antrenmana başla") { Task { await gym.startSport(exercises, defaultRest: defaultRest) } }
            }
        } else {
            Section("Çalışma / mola") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 8) {
                    ForEach(WorkoutText.studyChoices.indices, id: \.self) { i in
                        let pair = WorkoutText.studyChoices[i]
                        let on = work == pair.0 && rest == pair.1
                        Button { work = pair.0; rest = pair.1 } label: {
                            Text("\(pair.0) / \(pair.1)").font(.subheadline.bold()).frame(maxWidth: .infinity).padding(.vertical, 10)
                                .foregroundStyle(on ? Color.black : Color.primary)
                                .background(on ? accent : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                }.padding(.vertical, 4)
                Stepper("Çalışma: \(work) dk", value: $work, in: 5...240, step: 5)
                Stepper("Mola: \(rest) dk", value: $rest, in: 1...60)
            }
            Section {
                bigButton("Derse başla") { Task { await gym.startStudy(work: work, rest: rest) } }
            } footer: { Text("Süre bitince alarm çalar. COOLDOWN’a basınca mola başlar; basmazsan sayaç fazla çalışmayı saymaya devam eder.") }
        }
    }

    // MARK: Running

    @ViewBuilder private func running(_ s: Gym.Session) -> some View {
        Section {
            VStack(spacing: 10) {
                if s.sport {
                    if let ex = gym.current {
                        Text(ex.name).font(.title2.bold())
                        Text("Set \(s.set)/\(ex.sets)" + (ex.reps.isEmpty ? "" : " · \(ex.reps) tekrar")).font(.headline).foregroundStyle(.secondary)
                    } else {
                        Text("Set \(s.set)").font(.title2.bold())
                    }
                } else {
                    Text(s.resting ? "Mola" : "Ders · \(s.round). tur").font(.title2.bold())
                    Text("\(s.work) dk çalış · \(s.rest) dk mola").font(.subheadline).foregroundStyle(.secondary)
                }
                let anchor = s.resting ? (s.restEnd ?? .now) : (s.sport ? s.phaseStart : (s.workEnd ?? .now))
                Text(anchor, style: .timer).font(.system(size: 64, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(s.resting ? Color.cyan : accent)
                Text(s.resting ? "Mola geri sayımı" : (s.sport ? "Set süresi" : ((s.workEnd ?? .distantFuture) < .now ? "Süre doldu, fazla çalışma" : "Kalan süre")))
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    Task { if s.resting { await gym.work() } else { await gym.cooldown() } }
                } label: {
                    Text(s.resting ? "BAŞLA" : "COOLDOWN").font(.title.weight(.black)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(.vertical, 28)
                        .background(s.resting ? Color.cyan : accent, in: RoundedRectangle(cornerRadius: 24))
                }.buttonStyle(.plain)
            }.frame(maxWidth: .infinity).padding(.vertical, 8)
        }
        if s.sport, !s.exercises.isEmpty {
            Section("Program") {
                ForEach(Array(s.exercises.enumerated()), id: \.element.id) { i, ex in
                    HStack {
                        Image(systemName: i < s.index ? "checkmark.circle.fill" : (i == s.index ? "play.circle.fill" : "circle"))
                            .foregroundStyle(i <= s.index ? accent : .secondary)
                        Text(ex.name)
                        Spacer()
                        Text("\(ex.sets)×\(ex.reps.isEmpty ? "?" : ex.reps) · \(WorkoutText.restTitle(ex.rest))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        Section {
            Button("Bitir", role: .destructive) { Task { await gym.finish() } }
        } footer: { Text("Kart bildirim merkezinde durur; COOLDOWN’a oradan da basabilirsin.") }
    }

    private func restChips(selection: Int, choose: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(WorkoutText.restChoices, id: \.self) { sec in
                Button { choose(sec) } label: {
                    Text(WorkoutText.restTitle(sec)).font(.footnote.bold()).frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundStyle(selection == sec ? Color.black : Color.primary)
                        .background(selection == sec ? accent : Color(.tertiarySystemFill), in: Capsule())
                }.buttonStyle(.plain)
            }
        }
    }

    private func bigButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 8)
        }.listRowBackground(accent)
    }
}

// MARK: - Cycle wheel

/// The whole cycle as a ring: period, PMS and fertile days as coloured slices, today marked,
/// and the day number in the middle. Pink with 🌸 for your own cycle, deep red with 💞 for a partner's.
struct CycleHero: View {
    let log: CycleLog
    let p: CyclePrediction
    let insights: CycleInsights
    private let cal = TurkeyCalendar.cal

    static func tint(_ log: CycleLog) -> Color { log.forPartner ? Color(red: 0.72, green: 0.08, blue: 0.2) : .pink }

    private var tint: Color { Self.tint(log) }
    private var length: Int { max(21, Int(p.averageCycle.rounded())) }

    var body: some View {
        VStack(spacing: 14) {
            header
            ring
            legend(tint: tint)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(background)
    }

    private var background: some View {
        let colors: [Color] = [tint.opacity(0.14), tint.opacity(0.03)]
        return RoundedRectangle(cornerRadius: 26).fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
    }

    private var header: some View {
        HStack {
            Text(log.forPartner ? "💞 Partnerinin döngüsü" : "🌸 Döngüm").font(.headline)
            Spacer()
            if p.cycleCount > 0 {
                Text("Tahmin: \(p.confidence)").font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 4)
                    .background(tint.opacity(0.15), in: Capsule())
            }
        }
    }

    private var ring: some View {
        let day = p.cycleDay()
        return ZStack {
            ForEach(0..<length, id: \.self) { i in sliceView(i) }
                .padding(10)
            if let day, log.predictsPeriods, p.lastStart != nil { marker(day) }
            center(day: day, length: length, tint: tint)
        }
        .frame(width: 220, height: 220)
    }

    private func sliceView(_ i: Int) -> some View {
        let from = CGFloat(i) / CGFloat(length) + 0.003
        let to = CGFloat(i + 1) / CGFloat(length) - 0.003
        let color: Color = slice(i + 1, tint: tint)
        return Circle().trim(from: from, to: to)
            .stroke(color, style: StrokeStyle(lineWidth: 20))
            .rotationEffect(.degrees(-90))
    }

    private func marker(_ day: Int) -> some View {
        let position: Double = Double(min(day, length)) - 0.5
        let angle: Double = position / Double(length) * 2 * Double.pi - Double.pi / 2
        let x: CGFloat = CGFloat(cos(angle) * 100)
        let y: CGFloat = CGFloat(sin(angle) * 100)
        return Circle().fill(Color(.systemBackground)).frame(width: 28, height: 28)
            .overlay(Circle().stroke(Color.primary, lineWidth: 3))
            .offset(x: x, y: y)
    }

    @ViewBuilder private func center(day: Int?, length: Int, tint: Color) -> some View {
        VStack(spacing: 2) {
            if !log.predictsPeriods, let factor = log.factor {
                Text(factor.title).font(.headline).multilineTextAlignment(.center)
                Text("Tahminler duraklatıldı").font(.caption).foregroundStyle(.secondary)
            } else if let day, p.lastStart != nil {
                Text("\(day). gün").font(.system(size: 40, weight: .heavy, design: .rounded))
                Text(subtitle(day: day, length: length)).font(.subheadline.bold()).foregroundStyle(tint)
                    .multilineTextAlignment(.center)
            } else {
                Text(log.forPartner ? "💞" : "🌸").font(.system(size: 44))
                Text("Son regl tarihini gir").font(.caption).foregroundStyle(.secondary)
            }
        }.frame(width: 150)
    }

    private func subtitle(day: Int, length: Int) -> String {
        if day <= Int(p.averagePeriod.rounded()) { return log.forPartner ? "Regl dönemi 🫖" : "Regl dönemi" }
        if day > length { return "\(day - length) gün gecikme" }
        guard let next = p.nextStarts.first else { return "" }
        let left = cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: next).day ?? 0
        return left <= 0 ? "Regl bugün bekleniyor" : "Regle \(left) gün"
    }

    /// Colour of one day of the current cycle (1 = first day of the period).
    private func slice(_ k: Int, tint: Color) -> Color {
        guard let last = p.lastStart, let date = cal.date(byAdding: .day, value: k - 1, to: last) else { return Color(.tertiarySystemFill) }
        if k <= Int(p.averagePeriod.rounded()) { return tint }
        if !log.forPartner, let next = p.nextStarts.first, let window = insights.pmsWindow(before: next), date >= window.from, date <= window.to {
            return Color.purple.opacity(0.45)
        }
        if log.showsFertility {
            let level = p.fertility(date)
            if level != .low { return level.color }
        }
        return Color(.tertiarySystemFill)
    }

    private func legend(tint: Color) -> some View {
        HStack(spacing: 12) {
            swatch(tint, "Regl")
            if log.showsFertility {
                HStack(spacing: 3) {
                    ForEach([CyclePrediction.Level.medium, .high, .peak], id: \.rawValue) { l in
                        RoundedRectangle(cornerRadius: 2).fill(l.color).frame(width: 10, height: 10)
                    }
                    Text("Doğurganlık: az → çok")
                }
            }
            if !log.forPartner && !insights.pms.isEmpty { swatch(Color.purple.opacity(0.45), "PMS") }
        }
        .font(.caption2).foregroundStyle(.secondary)
    }

    private func swatch(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 3) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10); Text(text) }
    }
}

// MARK: - Çalışma programı

/// Add box on top (topic and your own dates), then the plan in date order; past topics folded away.
struct StudyScreen: View {
    @EnvironmentObject private var board: Board
    @State private var editing: StudyBlock?
    @State private var editingExam = false
    @State private var showPast = false
    @State private var importing: ImportDraft?
    @State private var photoPick: PhotosPickerItem?
    @State private var reading = false
    // The add box at the top.
    @State private var newTopic = ""
    @State private var newStart = TurkeyCalendar.cal.startOfDay(for: .now)
    @State private var newEnd = TurkeyCalendar.cal.startOfDay(for: .now)
    @State private var oneDay = true
    @State private var newPages = ""
    @State private var newDaily = false
    @FocusState private var topicFocused: Bool
    private let cal = TurkeyCalendar.cal

    struct ImportDraft: Identifiable { let id = UUID(); var text: String }

    var body: some View {
        let today = cal.startOfDay(for: .now)
        let todays = board.studyPlan.blocks(on: today)
        let upcoming = board.studyPlan.blocks.filter { $0.end >= today && !$0.covers(today) }
        let past = Array(board.studyPlan.blocks.filter { $0.end < today }.reversed())
        NavigationStack {
            List {
                addSection
                examSection
                if !todays.isEmpty { todaySection(todays) }
                Section {
                    if upcoming.isEmpty && todays.isEmpty {
                        Text("Henüz plan yok. Yukarıdan konu ve tarih seçip ekle.").foregroundStyle(.secondary)
                    }
                    ForEach(upcoming) { b in blockRow(b) }
                } header: { Text("Planım") }
                if !past.isEmpty {
                    Section {
                        DisclosureGroup("Geçmiş konular (\(past.count))", isExpanded: $showPast) {
                            ForEach(past) { b in blockRow(b) }
                        }
                    }
                }
            }
            .navigationTitle("Çalışma programı")
            .toolbar {
                Button { editingExam = true } label: { Image(systemName: "flag.checkered") }.accessibilityLabel("Sınav tarihi")
            }
            .sheet(item: $editing) { StudyBlockEditor(block: $0).environmentObject(board) }
            .sheet(isPresented: $editingExam) { ExamEditor().environmentObject(board) }
            .sheet(item: $importing) { StudyImportSheet(text: $0.text).environmentObject(board) }
            // Each tab shows the messages raised while it is in front.
            .alert("Çalışma programı", isPresented: Binding(get: { board.tab == 2 && board.message != nil }, set: { if !$0 { board.message = nil } })) {
                Button("Tamam") { board.message = nil }
            } message: { Text(board.message ?? "") }
            .task(id: photoPick) {
                guard let pick = photoPick else { return }
                reading = true
                defer { reading = false; photoPick = nil }
                guard let raw = try? await pick.loadTransferable(type: Data.self) else {
                    board.message = "Fotoğraf açılamadı."; return
                }
                importing = ImportDraft(text: await MeetingForm.readText(from: raw))
            }
        }
    }

    /// Topic, days, add: the dates are yours to choose.
    private var addSection: some View {
        Section {
            TextField("Ne çalışacaksın? (ör. Farmakoloji)", text: $newTopic)
                .focused($topicFocused).submitLabel(.done).onSubmit(addNew)
            StudyLengthChips(start: newStart, end: newEnd) { days in
                oneDay = days == 1
                newEnd = cal.date(byAdding: .day, value: days - 1, to: newStart)!
            }
            DatePicker(oneDay ? "Gün" : "Başlangıç", selection: Binding(get: { newStart }, set: { d in
                // Moving the start keeps the chosen length (3 days stays 3 days).
                let length = max(0, cal.dateComponents([.day], from: newStart, to: newEnd).day ?? 0)
                newStart = cal.startOfDay(for: d)
                newEnd = cal.date(byAdding: .day, value: length, to: newStart)!
            }), displayedComponents: .date)
            if !oneDay {
                DatePicker("Bitiş", selection: $newEnd, in: newStart..., displayedComponents: .date)
            }
            HStack {
                TextField("Sayfa (isteğe bağlı)", text: $newPages).keyboardType(.numberPad)
                if !oneDay {
                    Picker("Sayfa", selection: $newDaily) {
                        Text("Toplam").tag(false)
                        Text("Günlük").tag(true)
                    }.pickerStyle(.segmented).frame(width: 150)
                }
            }
            Button(action: addNew) {
                Label("Ekle", systemImage: "plus").font(.headline).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .listRowBackground(accent)
            .disabled(newTopic.trimmingCharacters(in: .whitespaces).isEmpty)
            HStack {
                Button { importing = ImportDraft(text: "") } label: {
                    Label("Yazarak toplu ekle", systemImage: "text.badge.plus").font(.subheadline)
                }.buttonStyle(.borderless)
                Spacer()
                PhotosPicker(selection: $photoPick, matching: .images) {
                    if reading { ProgressView() } else { Label("Fotoğraftan", systemImage: "camera.viewfinder").font(.subheadline) }
                }.buttonStyle(.borderless)
            }
        } header: { Text("Yeni konu") } footer: {
            Text("Toplu eklemede “1-5 ocak farma, 6-10 ocak mikrop” gibi yazabilir ya da programın fotoğrafını seçebilirsin.")
        }
    }

    private func addNew() {
        let topic = newTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !topic.isEmpty else { return }
        var plan = board.studyPlan
        var block = StudyBlock(start: newStart, end: oneDay ? newStart : max(newStart, newEnd), topic: topic)
        if let count = Int(newPages.trimmingCharacters(in: .whitespaces)), count > 0 {
            if newDaily && !oneDay { block.dailyPages = count } else { block.pages = count }
        }
        plan.set(block)
        board.saveStudy(plan)
        newTopic = ""
        newPages = ""
        topicFocused = false
        // The next topic usually starts the day after this one ends.
        let next = cal.date(byAdding: .day, value: 1, to: oneDay ? newStart : max(newStart, newEnd))!
        let length = cal.dateComponents([.day], from: newStart, to: newEnd).day ?? 0
        newStart = next
        newEnd = oneDay ? next : cal.date(byAdding: .day, value: length, to: next)!
    }

    @ViewBuilder private var examSection: some View {
        if let days = board.studyPlan.daysToExam(), days >= 0, let date = board.studyPlan.examDate {
            Section {
                Button { editingExam = true } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(board.studyPlan.examTitle?.isEmpty == false ? board.studyPlan.examTitle! : "Sınav").font(.headline)
                            Text(date, format: .dateTime.day().month(.wide).weekday(.wide)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(days == 0 ? "Bugün" : "\(days) gün").font(.title.bold()).foregroundStyle(accent)
                    }
                }.buttonStyle(.plain)
            }
        }
    }

    private func todaySection(_ blocks: [StudyBlock]) -> some View {
        Section("Bugün") {
            ForEach(blocks) { block in
                VStack(alignment: .leading, spacing: 6) {
                    Button { editing = block } label: {
                        HStack {
                            Text(block.topic).font(.title3.bold()).foregroundStyle(.primary)
                            Spacer()
                            Text(span(block)).font(.caption.bold()).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                    if !block.items.isEmpty {
                        ProgressView(value: block.progress).tint(StudyColor.of(block))
                    }
                    if let goal = block.target(on: .now) { pageRow(block, goal: goal) }
                }
                .padding(12)
                .background(StudyColor.of(block).opacity(0.18), in: RoundedRectangle(cornerRadius: 14))
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                ForEach(block.items) { item in
                    Button { toggle(item.id, in: block) } label: {
                        HStack {
                            Image(systemName: item.done ? "checkmark.circle.fill" : "circle").foregroundStyle(item.done ? accent : .secondary)
                            Text(item.title).strikethrough(item.done).foregroundStyle(item.done ? Color.secondary : Color.primary)
                        }
                    }
                }
            }
        }
    }

    /// Today's pages: the target, what is read, and quick buttons to log more.
    private func pageRow(_ block: StudyBlock, goal: Int) -> some View {
        let read = block.read(on: .now)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(read >= goal && goal > 0 ? "Bugünkü \(goal) sayfa tamam 🎉" : "Bugün \(goal) sayfa · \(read) okundu")
                    .font(.subheadline.bold())
                Spacer()
                if let total = block.pageGoal {
                    Text("\(block.readTotal)/\(total)").font(.caption.bold().monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            ProgressView(value: goal > 0 ? min(1, Double(read) / Double(goal)) : 1).tint(StudyColor.of(block))
            HStack(spacing: 8) {
                ForEach([5, 10, 25], id: \.self) { n in
                    Button("+\(n)") { logPages(n, in: block) }.buttonStyle(.bordered).tint(StudyColor.of(block))
                }
                Spacer()
                Button("−5") { logPages(-5, in: block) }.buttonStyle(.bordered).tint(.secondary).disabled(read == 0)
            }.font(.subheadline.bold())
        }
    }

    private func logPages(_ n: Int, in block: StudyBlock) {
        var plan = board.studyPlan
        guard var b = plan.blocks.first(where: { $0.id == block.id }) else { return }
        b.addRead(n, on: .now)
        plan.set(b)
        board.saveStudy(plan)
    }

    private func blockRow(_ b: StudyBlock) -> some View {
        Button { editing = b } label: {
            HStack(alignment: .center) {
                RoundedRectangle(cornerRadius: 2).fill(StudyColor.of(b)).frame(width: 5, height: 30)
                Text(span(b)).font(.caption.bold().monospacedDigit()).foregroundStyle(Color.secondary).frame(width: 88, alignment: .leading)
                Text(b.topic).font(.headline).foregroundStyle(Color.primary).lineLimit(2)
                Spacer()
                if let goal = b.pageGoal {
                    Text(b.dailyPages != nil ? "günde \(b.dailyPages!) sf" : "\(b.readTotal)/\(goal) sf")
                        .font(.caption.bold().monospacedDigit()).foregroundStyle(Color.secondary)
                } else if !b.items.isEmpty {
                    Text("\(b.items.filter(\.done).count)/\(b.items.count)").font(.caption.bold().monospacedDigit()).foregroundStyle(Color.secondary)
                }
            }
        }
        .swipeActions {
            Button(role: .destructive) { remove(b) } label: { Label("Sil", systemImage: "trash") }
        }
    }

    private func span(_ b: StudyBlock) -> String {
        if b.isSingleDay { return b.start.formatted(.home.weekday(.abbreviated).day().month(.abbreviated)) }
        return "\(b.start.formatted(.home.day().month(.abbreviated))) – \(b.end.formatted(.home.day().month(.abbreviated)))"
    }

    private func toggle(_ id: UUID, in block: StudyBlock) {
        var plan = board.studyPlan
        var b = block
        if let i = b.items.firstIndex(where: { $0.id == id }) { b.items[i].done.toggle() }
        plan.set(b)
        board.saveStudy(plan)
    }

    private func remove(_ block: StudyBlock) {
        var plan = board.studyPlan
        plan.blocks.removeAll { $0.id == block.id }
        board.saveStudy(plan)
    }
}

/// One topic: its days, sub-topics and a note.
struct StudyBlockEditor: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var block: StudyBlock
    @State private var newItem = ""
    /// 0 = no pages, 1 = total for the topic, 2 = the same every day.
    @State private var pageMode: Int
    @State private var pageText: String
    init(block: StudyBlock) {
        _block = State(initialValue: block)
        _pageMode = State(initialValue: (block.dailyPages ?? 0) > 0 ? 2 : ((block.pages ?? 0) > 0 ? 1 : 0))
        _pageText = State(initialValue: (block.dailyPages ?? block.pages).map(String.init) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Konu") {
                    TextField("ör. Farmakoloji: Antibiyotikler", text: $block.topic, axis: .vertical)
                    HStack(spacing: 8) {
                        ForEach(StudyColor.palette.indices, id: \.self) { i in
                            Button { block.color = i } label: {
                                Circle().fill(StudyColor.palette[i]).frame(width: 26, height: 26)
                                    .overlay(Circle().stroke(Color.primary, lineWidth: block.colorIndex == i ? 2.5 : 0))
                            }.buttonStyle(.borderless)
                        }
                    }
                    if block.color != nil {
                        Button("Rengi konu seçsin") { block.color = nil }.font(.footnote)
                    }
                }
                Section {
                    StudyLengthChips(start: block.start, end: block.end) { days in
                        block.end = TurkeyCalendar.cal.date(byAdding: .day, value: days - 1, to: block.start)!
                    }
                    DatePicker(block.isSingleDay ? "Gün" : "Başlangıç", selection: Binding(get: { block.start }, set: { new in
                        let length = TurkeyCalendar.cal.dateComponents([.day], from: block.start, to: block.end).day ?? 0
                        block.start = new
                        block.end = TurkeyCalendar.cal.date(byAdding: .day, value: length, to: new)!
                    }), displayedComponents: .date)
                    if !block.isSingleDay {
                        DatePicker("Bitiş", selection: $block.end, in: block.start..., displayedComponents: .date)
                    }
                } header: { Text("Ne zaman") }
                Section {
                    Picker("Sayfa hedefi", selection: $pageMode) {
                        Text("Yok").tag(0)
                        Text("Toplam").tag(1)
                        Text("Günlük").tag(2)
                    }.pickerStyle(.segmented)
                    if pageMode != 0 {
                        TextField(pageMode == 1 ? "Konunun toplam sayfası" : "Günde kaç sayfa", text: $pageText).keyboardType(.numberPad)
                    }
                    if block.readTotal > 0 {
                        LabeledContent("Okunan", value: "\(block.readTotal) sayfa")
                        Button("Okunanları sıfırla", role: .destructive) { block.pagesRead = nil }
                    }
                } header: { Text("Sayfa") } footer: {
                    Text(pageMode == 1 ? "Toplam sayfa günlere bölünür; bir gün az okursan kalanı sonraki günlere dağılır." : "Bugün bölümünde okuduğun sayfaları +5, +10, +25 ile işaretlersin.")
                }
                Section {
                    ForEach($block.items) { $item in
                        HStack {
                            Button { item.done.toggle() } label: {
                                Image(systemName: item.done ? "checkmark.circle.fill" : "circle").foregroundStyle(item.done ? accent : .secondary)
                            }.buttonStyle(.borderless)
                            TextField("Alt başlık", text: $item.title)
                        }
                    }
                    .onDelete { block.items.remove(atOffsets: $0) }
                    .onMove { block.items.move(fromOffsets: $0, toOffset: $1) }
                    HStack {
                        TextField("Alt başlık ekle", text: $newItem).onSubmit(add)
                        Button(action: add) { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(accent) }
                            .buttonStyle(.borderless).disabled(newItem.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: { Text("Alt başlıklar") } footer: { Text("Silmek için sola kaydır.") }
                Section("Not") { TextField("Kaynak, sayfa aralığı…", text: $block.note, axis: .vertical) }
                if board.studyPlan.blocks.contains(where: { $0.id == block.id }) {
                    Section {
                        Button("Bu konuyu sil", role: .destructive) {
                            var plan = board.studyPlan
                            plan.blocks.removeAll { $0.id == block.id }
                            board.saveStudy(plan)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Çalışma konusu").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        add()
                        block.topic = block.topic.trimmingCharacters(in: .whitespacesAndNewlines)
                        block.items.removeAll { $0.title.trimmingCharacters(in: .whitespaces).isEmpty }
                        let count = Int(pageText.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
                        block.pages = pageMode == 1 ? count : nil
                        block.dailyPages = pageMode == 2 ? count : nil
                        var plan = board.studyPlan
                        plan.set(block)
                        board.saveStudy(plan)
                        dismiss()
                    }.disabled(block.topic.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func add() {
        let text = newItem.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        block.items.append(.init(title: text))
        newItem = ""
    }
}

/// Paste or photograph a schedule; check what was understood before adding it.
struct StudyImportSheet: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var found: [StudyBlock] = []
    @State private var skipped: Set<UUID> = []
    init(text: String) { _text = State(initialValue: text) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("ör. 1-5 ocak farma\n6-10 ocak mikrop\n15 Ocak Biyokimya", text: $text, axis: .vertical)
                        .lineLimit(4...12)
                } header: { Text("Program") } footer: {
                    Text("Her satırda tarih ve konu olsun: “1-5 ocak farma”, “12.01-18.01 Patoloji”, “15 Ocak Biyokimya”. Fotoğraftan okunan yazıyı burada düzeltebilirsin.")
                }
                Section {
                    if found.isEmpty {
                        Text("Henüz tarihli bir konu bulamadım.").foregroundStyle(.secondary)
                    }
                    ForEach($found) { $b in
                        HStack {
                            Button {
                                if skipped.contains(b.id) { skipped.remove(b.id) } else { skipped.insert(b.id) }
                            } label: {
                                Image(systemName: skipped.contains(b.id) ? "circle" : "checkmark.circle.fill")
                                    .foregroundStyle(skipped.contains(b.id) ? .secondary : accent)
                            }.buttonStyle(.borderless)
                            VStack(alignment: .leading, spacing: 2) {
                                TextField("Konu", text: $b.topic).font(.headline)
                                Text(span(b)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Anladıklarım (\(found.count - skipped.count))") } footer: {
                    if !found.isEmpty { Text("Eklemek istemediklerinin işaretini kaldır. Konu adlarını burada düzeltebilirsin.") }
                }
            }
            .navigationTitle("Programı ekle").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ekle") {
                        var plan = board.studyPlan
                        for b in found where !skipped.contains(b.id) && !b.topic.trimmingCharacters(in: .whitespaces).isEmpty { plan.set(b) }
                        board.saveStudy(plan)
                        dismiss()
                    }.disabled(found.count == skipped.count)
                }
            }
            .onAppear { reparse() }
            .onChange(of: text) { _, _ in reparse() }
        }
    }

    private func reparse() {
        found = StudyText.parse(text)
        skipped = []
    }

    private func span(_ b: StudyBlock) -> String {
        if b.isSingleDay { return b.start.formatted(.home.weekday(.wide).day().month(.wide)) }
        return "\(b.start.formatted(.home.day().month(.wide))) – \(b.end.formatted(.home.day().month(.wide)))"
    }
}

struct ExamEditor: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var hasDate = true
    @State private var date = TurkeyCalendar.cal.date(byAdding: .month, value: 1, to: .now) ?? .now

    var body: some View {
        NavigationStack {
            Form {
                TextField("Sınavın adı (ör. TUS)", text: $title)
                Toggle("Sınav tarihi var", isOn: $hasDate)
                if hasDate { DatePicker("Tarih", selection: $date, displayedComponents: .date) }
            }
            .navigationTitle("Sınav").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        var plan = board.studyPlan
                        plan.examTitle = title.trimmingCharacters(in: .whitespaces).isEmpty ? nil : title
                        plan.examDate = hasDate ? date : nil
                        board.saveStudy(plan)
                        dismiss()
                    }
                }
            }
            .onAppear {
                title = board.studyPlan.examTitle ?? ""
                hasDate = board.studyPlan.examDate != nil || board.studyPlan.examTitle == nil
                if let d = board.studyPlan.examDate { date = d }
            }
        }
    }
}

/// Colours for study topics: bright enough for a band, readable in light and dark mode.
enum StudyColor {
    static let palette: [Color] = [
        Color(red: 0.95, green: 0.45, blue: 0.35),   // coral
        Color(red: 0.25, green: 0.60, blue: 0.95),   // blue
        Color(red: 0.30, green: 0.75, blue: 0.45),   // green
        Color(red: 0.70, green: 0.45, blue: 0.90),   // purple
        Color(red: 0.98, green: 0.70, blue: 0.20),   // amber
        Color(red: 0.20, green: 0.75, blue: 0.75),   // teal
        Color(red: 0.92, green: 0.40, blue: 0.65),   // pink
        Color(red: 0.55, green: 0.60, blue: 0.70),   // slate
    ]
    static func of(_ block: StudyBlock) -> Color { palette[block.colorIndex % palette.count] }
}

/// Quick lengths for a study topic: 1, 3 or 5 days, 1 or 2 weeks. The end date picker stays for anything else.
struct StudyLengthChips: View {
    let start: Date
    let end: Date
    let choose: (Int) -> Void
    static let choices: [(days: Int, title: String)] = [(1, "1 gün"), (3, "3 gün"), (5, "5 gün"), (7, "1 hafta"), (14, "2 hafta")]

    var body: some View {
        let current = (TurkeyCalendar.cal.dateComponents([.day], from: start, to: end).day ?? 0) + 1
        HStack(spacing: 6) {
            ForEach(Self.choices, id: \.days) { c in
                Button { choose(c.days) } label: {
                    Text(c.title).font(.footnote.bold()).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundStyle(current == c.days ? Color.black : Color.primary)
                        .background(current == c.days ? accent : Color(.tertiarySystemFill), in: Capsule())
                }.buttonStyle(.borderless)
            }
        }
    }
}
