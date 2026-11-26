import SwiftUI

struct CalendarScreen: View {
    @EnvironmentObject private var board: Board
    @State private var annual: AnnualDay?
    @State private var edit: Reminder?
    @State private var showAnnuals = false
    @State private var jump = false
    private let cal = TurkeyCalendar.cal
    private var selected: Date { cal.startOfDay(for: board.calendarDate) }
    private var year: Int { cal.component(.year, from: selected) }

    var body: some View {
        let entries = TurkeyCalendar.days(year, preferences: board.calendarPrefs)
        let agenda = entries.filter { $0.date <= selected && selected <= $0.last }
        NavigationStack {
            List {
                Section {
                    HStack {
                        Button { moveMonth(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Önceki ay")
                        Spacer()
                        Button { jump.toggle() } label: {
                            Text(selected, format: .dateTime.month(.wide).year()).font(.headline)
                        }
                        Spacer()
                        Button { moveMonth(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Sonraki ay")
                    }.buttonStyle(.borderless)
                    if jump { DatePicker("Tarihe git", selection: $board.calendarDate, displayedComponents: .date) }
                    monthGrid(entries).listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                    Button("Bugün") { board.calendarDate = .now }
                }
                Section {
                    ForEach(agenda) { entry in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(entry.title).font(.headline)
                                Text(entry.kind).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let id = entry.annualID {
                                Button("Düzenle") { annual = board.calendarPrefs.annual.first { $0.id == id } }
                            } else {
                                let enabled = entry.alerts(board.calendarPrefs)
                                Button {
                                    board.changeCalendar { $0.overrides[entry.preferenceKey] = !enabled }
                                } label: {
                                    Image(systemName: enabled ? "bell.fill" : "bell.slash")
                                        .frame(width: 44, height: 44)
                                }.accessibilityLabel(entry.title + (enabled ? ", paylaşım uyarısını kapat" : ", paylaşım uyarısını aç"))
                            }
                        }.buttonStyle(.borderless)
                    }
                    let tasks = board.items.filter { occurs($0, on: selected) }.sorted { $0.eventTime < $1.eventTime }
                    ForEach(tasks) { item in
                        Button { if !item.done { edit = item } } label: {
                            HStack {
                                Image(systemName: item.done ? "checkmark.circle" : (item.meeting == true ? "video" : "circle"))
                                Text(item.title)
                                Spacer()
                                Text(item.eventTime, style: .time)
                            }
                        }.disabled(item.done)
                    }
                    if agenda.isEmpty && tasks.isEmpty { Text("Bu gün için kayıt yok.").foregroundStyle(.secondary) }
                    Menu("Bu güne ekle") {
                        Button("Görev") { var item = Reminder(); item.start = chosenTime; edit = item }
                        Button("Toplantı") {
                            var item = Reminder()
                            item.meeting = true
                            item.meetingAt = chosenTime
                            item.start = chosenTime.addingTimeInterval(-1800)
                            item.alertAt = chosenTime.addingTimeInterval(-600)
                            edit = item
                        }
                        Button("Yıllık özel gün") { var item = AnnualDay(); item.date = selected; annual = item }
                    }
                } header: { Text(selected, format: .dateTime.weekday(.wide).day().month(.wide)) }
                  footer: { Text("Çanı açık günler bir gün önce, yıllık özel günler 2 gün ve 1 gün önce saat 09.00’da hatırlatılır.") }
                if TurkeyCalendar.religious[year] == nil {
                    Text(year < 2022 ? "Bu yıl için yalnızca kişisel kayıtlar gösteriliyor." : "Bu yıl için doğrulanmış dinî gün verisi yüklü değil.").font(.footnote)
                }
                DisclosureGroup("Takvim kaynakları") {
                    Link("Resmî tatiller ve dinî günler · Diyanet", destination: URL(string: "https://vakithesaplama.diyanet.gov.tr/icerik.php?icerik=153")!)
                }
            }
            .navigationTitle("Takvim")
            .toolbar { Button("Yıllık günler") { showAnnuals = true } }
            .sheet(isPresented: $showAnnuals) { AnnualList() }
            .sheet(item: $annual) { AnnualEditor(day: $0) }
            .sheet(item: $edit) { item in
                if item.meeting == true {
                    MeetingForm(item: item, confirmed: true, finish: { edit = nil; board.load() }, cancel: { edit = nil })
                } else { Editor(item: item) }
            }
            .alert("Takvim", isPresented: Binding(get: { board.tab == 1 && board.message != nil }, set: { if !$0 { board.message = nil } })) {
                Button("Tamam") { board.message = nil }
            } message: { Text(board.message ?? "") }
        }
    }

    private var chosenTime: Date {
        cal.isDate(selected, inSameDayAs: .now) ? .now : cal.date(bySettingHour: 9, minute: 0, second: 0, of: selected)!
    }
    private func occurs(_ item: Reminder, on date: Date) -> Bool {
        if cal.isDate(item.eventTime, inSameDayAs: date) { return true }
        return item.meeting == true && item.eventTime < date && (item.end ?? item.eventTime) > date
    }
    private func moveMonth(_ n: Int) {
        let first = cal.dateInterval(of: .month, for: selected)!.start
        let next = cal.date(byAdding: .month, value: n, to: first)!
        let day = min(cal.component(.day, from: selected), cal.range(of: .day, in: .month, for: next)!.count)
        board.calendarDate = TurkeyCalendar.offset(next, day - 1)
    }
    private func monthGrid(_ entries: [CalendarDay]) -> some View {
        let first = cal.dateInterval(of: .month, for: selected)!.start
        let padding = (cal.component(.weekday, from: first) + 5) % 7
        let count = cal.range(of: .day, in: .month, for: first)!.count
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 6) {
            ForEach(["Pzt","Sal","Çar","Per","Cum","Cmt","Paz"], id: \.self) { Text($0).font(.caption2) }
            ForEach(0..<padding, id: \.self) { _ in Color.clear.frame(height: 70) }
            ForEach(0..<count, id: \.self) { index in
                let date = TurkeyCalendar.offset(first, index)
                let marks = entries.filter { $0.date <= date && date <= $0.last }
                let isHoliday = { (d: CalendarDay) in d.kind == "Resmî tatil" || d.kind.hasPrefix("Yarım gün") }
                let holiday = marks.contains(where: isHoliday)
                // Personal days first so a birthday is never hidden behind a holiday.
                let shown = Array((marks.filter { $0.annualID != nil } + marks.filter(isHoliday) +
                                   marks.filter { $0.annualID == nil && !isHoliday($0) }).prefix(2))
                let hasTask = board.items.contains { occurs($0, on: date) }
                Button { board.calendarDate = date } label: {
                    VStack(spacing: 1) {
                        Text(String(index + 1)).font(.title3.weight(.semibold).monospacedDigit())
                            .foregroundStyle(holiday ? Color.red : Color.primary)
                        VStack(spacing: 0) {
                            ForEach(shown) { mark in
                                Text(mark.annualID == nil ? TurkeyCalendar.short(mark.title) : mark.title)
                                    .font(.system(size: 10.5, weight: mark.annualID == nil ? .medium : .bold))
                                    .foregroundStyle(mark.annualID != nil ? Color.indigo : (isHoliday(mark) ? Color.red : Color.orange))
                                    .lineLimit(shown.count == 1 ? 2 : 1).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                            }
                        }.frame(height: 30, alignment: .top)
                        Circle().fill(hasTask ? Color.secondary : Color.clear).frame(width: 4, height: 4)
                    }.frame(maxWidth: .infinity, minHeight: 70)
                        .background(date == selected ? Color.indigo.opacity(0.2) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
                    .accessibilityLabel(Text(date, format: .dateTime.day().month(.wide).year()))
                    .accessibilityValue(Text(marks.map(\.title).joined(separator: ", ")))
            }
        }
    }
}

struct AnnualList: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var edit: AnnualDay?
    var body: some View {
        NavigationStack {
            List {
                Button("Yıllık özel gün ekle") { edit = AnnualDay() }
                ForEach(board.calendarPrefs.annual.sorted { $0.name < $1.name }) { day in
                    Button { edit = day } label: {
                        HStack { Text(day.name); Spacer(); Text(day.date, format: .dateTime.day().month(.wide)) }
                    }
                }
            }.navigationTitle("Yıllık günler")
                .toolbar { Button("Kapat") { dismiss() } }
                .sheet(item: $edit) { AnnualEditor(day: $0) }
        }
    }
}

struct AnnualEditor: View {
    @EnvironmentObject private var board: Board
    @Environment(\.dismiss) private var dismiss
    @State private var day: AnnualDay
    @State private var deleting = false
    @State private var error: String?
    init(day: AnnualDay) { _day = State(initialValue: day) }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Ad veya başlık", text: $day.name)
                Picker("Tür", selection: $day.kind) {
                    ForEach(["Doğum günü","Yıl dönümü","Kişisel özel gün"], id: \.self) { Text($0).tag($0) }
                }
                DatePicker("İlk tarih", selection: $day.date, displayedComponents: .date)
                Text("Her yıl aynı gün tekrarlanır. 29 Şubat, artık olmayan yıllarda 28 Şubat’ta gösterilir.").font(.footnote)
                Toggle("2 gün ve 1 gün önce hatırlat", isOn: $day.notify)
                if board.calendarPrefs.annual.contains(where: { $0.id == day.id }) {
                    Button("Yıllık kaydı sil", role: .destructive) { deleting = true }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle("Yıllık özel gün")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Kaydet") {
                            day.name = day.name.trimmingCharacters(in: .whitespacesAndNewlines)
                            if board.changeCalendar({ prefs in
                                prefs.annual.removeAll { $0.id == day.id }
                                prefs.annual.append(day)
                            }) { dismiss() } else { error = board.message }
                        }.disabled(day.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .confirmationDialog("Bu kayıt ve gelecek tekrarları silinsin mi?", isPresented: $deleting) {
                    Button("Sil", role: .destructive) {
                        if board.changeCalendar({ prefs in prefs.annual.removeAll { $0.id == day.id } }) { dismiss() }
                        else { error = board.message }
                    }
                }
        }
    }
}
