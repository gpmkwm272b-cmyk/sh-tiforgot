import SwiftUI

struct CalendarScreen: View {
    @EnvironmentObject private var board: Board
    @State private var annual: AnnualDay?
    @State private var edit: Reminder?
    @State private var showAnnuals = false
    @State private var jump = false
    @StateObject private var phone = PhoneCalendar.shared
    @AppStorage("showPhoneCalendar") private var showPhone = false
    // Press and drag across days to pick a range, then choose what to add to it.
    @State private var dragAnchor: Date?
    @State private var dragCurrent: Date?
    @State private var pickedRange: ClosedRange<Date>?
    @State private var studyDraft: StudyBlock?
    @State private var cellFrames: [Date: CGRect] = [:]
    private let cal = TurkeyCalendar.cal

    private struct DayFrameKey: PreferenceKey {
        static var defaultValue: [Date: CGRect] = [:]
        static func reduce(value: inout [Date: CGRect], nextValue: () -> [Date: CGRect]) {
            value.merge(nextValue()) { $1 }
        }
    }

    private func day(at point: CGPoint) -> Date? {
        cellFrames.first { $0.value.contains(point) }?.key
    }

    private func inDrag(_ date: Date) -> Bool {
        guard let a = dragAnchor, let c = dragCurrent else { return false }
        return min(a, c) <= date && date <= max(a, c)
    }

    private var rangeTitle: String {
        guard let r = pickedRange else { return "" }
        if cal.isDate(r.lowerBound, inSameDayAs: r.upperBound) { return r.lowerBound.formatted(.home.day().month(.wide)) }
        return "\(r.lowerBound.formatted(.home.day().month(.wide))) – \(r.upperBound.formatted(.home.day().month(.wide)))"
    }
    private var selected: Date { cal.startOfDay(for: board.calendarDate) }
    private var year: Int { cal.component(.year, from: selected) }

    var body: some View {
        let entries = TurkeyCalendar.days(year, preferences: board.calendarPrefs)
        let agenda = entries.filter { $0.date <= selected && selected <= $0.last }
        let phoneEvents = showPhone ? phone.events(on: selected) : []
        NavigationStack {
            List {
                Section {
                    HStack {
                        Button { moveMonth(-1) } label: { Image(systemName: "chevron.left.circle.fill").font(.title2) }
                            .accessibilityLabel("Önceki ay")
                        Spacer()
                        Button { jump.toggle() } label: {
                            Text(selected, format: .dateTime.month(.wide).year()).font(.title3.bold()).foregroundStyle(.primary)
                        }
                        Spacer()
                        Button { moveMonth(1) } label: { Image(systemName: "chevron.right.circle.fill").font(.title2) }
                            .accessibilityLabel("Sonraki ay")
                    }.buttonStyle(.borderless).foregroundStyle(.secondary)
                    if jump { DatePicker("Tarihe git", selection: $board.calendarDate, displayedComponents: .date) }
                    monthGrid(entries).listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                }
                Section {
                    ForEach(board.studyPlan.blocks(on: selected)) { block in
                        Button { board.tab = 2 } label: {
                            Label { Text(block.topic).foregroundStyle(.primary) } icon: { Image(systemName: "book.closed.fill").foregroundStyle(StudyColor.of(block)) }
                        }
                    }
                    ForEach(agenda) { entry in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 2).fill(color(entry)).frame(width: 4, height: 34)
                            VStack(alignment: .leading) {
                                Text(entry.title).font(.headline)
                                Text(entry.kind).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let id = entry.annualID {
                                Button("Düzenle") { annual = board.calendarPrefs.annual.first { $0.id == id } }.font(.subheadline.bold())
                            } else {
                                let enabled = entry.alerts(board.calendarPrefs)
                                Button {
                                    board.changeCalendar { $0.overrides[entry.preferenceKey] = !enabled }
                                } label: {
                                    Image(systemName: enabled ? "bell.fill" : "bell.slash")
                                        .foregroundStyle(enabled ? accent : Color.secondary)
                                        .frame(width: 44, height: 44)
                                }.accessibilityLabel(entry.title + (enabled ? ", hatırlatmayı kapat" : ", hatırlatmayı aç"))
                            }
                        }.buttonStyle(.borderless)
                    }
                    ForEach(board.deadlines.filter { $0.finished == nil && cal.isDate($0.due, inSameDayAs: selected) }) { deadline in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 2).fill(Color.red).frame(width: 4, height: 34)
                            VStack(alignment: .leading) {
                                Text("⏳ " + deadline.title).font(.headline)
                                Text("Deadline").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(deadline.due, style: .time).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(phoneEvents, id: \.eventIdentifier) { event in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 2).fill(Color(cgColor: event.calendar.cgColor)).frame(width: 4, height: 34)
                            VStack(alignment: .leading) {
                                Text(event.title ?? "Etkinlik").font(.headline)
                                Text(event.isAllDay ? "Tüm gün · iPhone takvimi" : "iPhone takvimi").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !event.isAllDay { Text(event.startDate, style: .time).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                    let tasks = board.items.filter { occurs($0, on: selected) }.sorted { $0.eventTime < $1.eventTime }
                    ForEach(tasks) { item in
                        Button { if !item.done { edit = item } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.done ? "checkmark.circle.fill" : (item.meeting == true ? "video.fill" : "circle"))
                                    .foregroundStyle(item.done ? accent : Color.secondary)
                                Text(item.title).foregroundStyle(.primary).strikethrough(item.done)
                                Spacer()
                                Text(item.allDay == true ? "Gün boyu" : item.eventTime.formatted(.home.hour(.twoDigits(amPM: .omitted)).minute())).foregroundStyle(.secondary)
                            }
                        }.disabled(item.done)
                    }
                    if agenda.isEmpty && tasks.isEmpty && phoneEvents.isEmpty && !hasStudyOrDeadline {
                        Text("Bu gün için kayıt yok.").foregroundStyle(.secondary)
                    }
                    Menu {
                        Button { var item = Reminder(); item.start = chosenTime; edit = item } label: { Label("Görev", systemImage: "checkmark.circle") }
                        Button {
                            var item = Reminder()
                            item.meeting = true
                            item.meetingAt = chosenTime
                            item.start = TurkeyCalendar.cal.startOfDay(for: chosenTime)
                            item.alertAt = chosenTime.addingTimeInterval(-1800)
                            edit = item
                        } label: { Label("Toplantı", systemImage: "video") }
                        Button { var item = AnnualDay(); item.date = selected; annual = item } label: { Label("Yıllık özel gün", systemImage: "gift") }
                    } label: {
                        Label("Bu güne ekle", systemImage: "plus.circle.fill").font(.headline)
                    }
                } header: {
                    Text(selected, format: .dateTime.weekday(.wide).day().month(.wide)).font(.headline).textCase(nil).foregroundStyle(.primary)
                } footer: { Text("Çanı açık günler bir gün önce, yıllık özel günler 2 gün ve 1 gün önce saat 09.00’da hatırlatılır.") }
                if TurkeyCalendar.religious[year] == nil {
                    Text(year < 2022 ? "Bu yıl için yalnızca kişisel kayıtlar gösteriliyor." : "Bu yıl için doğrulanmış dinî gün verisi yüklü değil.").font(.footnote)
                }
            }
            .scrollDisabled(dragAnchor != nil)   // a range drag must not scroll the list
            .navigationTitle("Takvim")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Bugün") { board.calendarDate = .now }.bold() }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showAnnuals = true } label: { Label("Yıllık günler", systemImage: "gift") }
                        Toggle(isOn: Binding(get: { showPhone }, set: { value in
                            Task {
                                if value {
                                    showPhone = await phone.enable()
                                    if !showPhone { board.message = "Takvim izni kapalı. Ayarlar > Shoot, I Forgot > Takvimler bölümünden izin ver." }
                                } else { showPhone = false }
                                phone.load(year: year)
                            }
                        })) { Label("iPhone takvimini göster", systemImage: "calendar") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .task(id: year) { if showPhone { phone.load(year: year) } }
            .sheet(isPresented: $showAnnuals) { AnnualList() }
            .sheet(item: $annual) { AnnualEditor(day: $0) }
            .sheet(item: $studyDraft) { StudyBlockEditor(block: $0).environmentObject(board) }
            .confirmationDialog(rangeTitle, isPresented: Binding(get: { pickedRange != nil }, set: { if !$0 { pickedRange = nil } }),
                                titleVisibility: .visible) {
                Button("Çalışma konusu ekle") {
                    if let r = pickedRange { studyDraft = StudyBlock(start: r.lowerBound, end: r.upperBound) }
                    pickedRange = nil
                }
                Button("Görev ekle") {
                    if let r = pickedRange {
                        var item = Reminder()
                        item.start = cal.date(bySettingHour: 9, minute: 0, second: 0, of: r.lowerBound) ?? r.lowerBound
                        // A range becomes a task that stays listed until the end of its last day.
                        if r.upperBound > r.lowerBound { item.end = cal.date(byAdding: .day, value: 1, to: r.upperBound) }
                        edit = item
                    }
                    pickedRange = nil
                }
                Button("Vazgeç", role: .cancel) { pickedRange = nil }
            }
            .sheet(item: $edit) { item in
                if item.meeting == true {
                    MeetingForm(item: item, confirmed: true, finish: { edit = nil; board.load(); board.askForAlerts() }, cancel: { edit = nil })
                } else { Editor(item: item) }
            }
            .alert("Takvim", isPresented: Binding(get: { board.tab == 1 && board.message != nil }, set: { if !$0 { board.message = nil } })) {
                Button("Tamam") { board.message = nil }
            } message: { Text(board.message ?? "") }
        }
    }

    private func isHoliday(_ d: CalendarDay) -> Bool { d.kind == "Resmî tatil" || d.kind.hasPrefix("Yarım gün") }
    private func color(_ d: CalendarDay) -> Color { d.annualID != nil ? .purple : (isHoliday(d) ? .red : .orange) }


    private var hasStudyOrDeadline: Bool {
        !board.studyPlan.blocks(on: selected).isEmpty
            || board.deadlines.contains { $0.finished == nil && cal.isDate($0.due, inSameDayAs: selected) }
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
        // Plain rows of seven (not a lazy grid): inside a List a lazy grid mis-measures its height
        // and leaves a large empty space above the month.
        let cells: [Int?] = Array(repeating: nil, count: padding) + (0..<count).map { Optional($0) }
        let rows = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
        return VStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(["Pzt","Sal","Çar","Per","Cum","Cmt","Paz"], id: \.self) {
                    Text($0).font(.caption.bold()).foregroundStyle(["Cmt", "Paz"].contains($0) ? Color.secondary : Color.primary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(rows.indices, id: \.self) { r in
                HStack(alignment: .top, spacing: 2) {
                    ForEach(0..<7, id: \.self) { c in
                        if c < rows[r].count, let index = rows[r][c] {
                            let date = TurkeyCalendar.offset(first, index)
                            dayCell(date, number: index + 1, entries: entries)
                                .background(GeometryReader { g in
                                    Color.clear.preference(key: DayFrameKey.self, value: [date: g.frame(in: .named("monthGrid"))])
                                })
                                .overlay(RoundedRectangle(cornerRadius: 10).fill(accent.opacity(inDrag(date) ? 0.35 : 0)).allowsHitTesting(false))
                        } else {
                            Color.clear.frame(maxWidth: .infinity, minHeight: 84)
                        }
                    }
                }
            }
        }
        .coordinateSpace(name: "monthGrid")
        .onPreferenceChange(DayFrameKey.self) { cellFrames = $0 }
        .overlay(alignment: .topLeading) { studyOverlay(first: first, count: count) }
        .simultaneousGesture(rangeGesture)
    }

    /// One piece of a study topic's band: the days it covers in one week row of the month.
    private struct BandPiece: Identifiable {
        let id: String
        let rect: CGRect
        let color: Color
        let title: String
        let roundStart: Bool
        let roundEnd: Bool
    }

    /// Study topics as single coloured bands across their days, with the name written once in
    /// the middle; a band that crosses into the next week continues on the next row.
    private func bandPieces(first: Date, count: Int) -> [BandPiece] {
        let days = (0..<count).map { TurkeyCalendar.offset(first, $0) }
        guard let monthEnd = days.last else { return [] }
        let blocks = board.studyPlan.blocks.filter { $0.start <= monthEnd && $0.end >= first }
        var pieces: [BandPiece] = []
        // Week start → the days each lane already uses. Topics on different days share the bottom
        // lane; only overlapping ones go up (there is room for two).
        var used: [Date: [(lane: Int, from: Date, to: Date)]] = [:]
        for b in blocks.sorted(by: { $0.start < $1.start }) {
            let covered = days.filter { b.covers($0) }
            let rows = Dictionary(grouping: covered) { StudyPlan.weekStart($0) }
            for (week, rowDays) in rows {
                guard let s = rowDays.min(), let e = rowDays.max(),
                      let fs = cellFrames[s], let fe = cellFrames[e] else { continue }
                let taken = used[week, default: []]
                guard let lane = (0..<2).first(where: { l in !taken.contains { $0.lane == l && $0.from <= e && s <= $0.to } }) else { continue }
                used[week, default: []].append((lane, s, e))
                let height: CGFloat = 15
                let y = fs.maxY - 3 - CGFloat(lane + 1) * (height + 2)   // first band at the bottom, clear of the day labels
                pieces.append(BandPiece(id: "\(b.id)-\(week.timeIntervalSince1970)",
                                        rect: CGRect(x: fs.minX + 2, y: y, width: fe.maxX - fs.minX - 4, height: height),
                                        color: StudyColor.of(b), title: b.topic,
                                        roundStart: cal.isDate(s, inSameDayAs: b.start), roundEnd: cal.isDate(e, inSameDayAs: b.end)))
            }
        }
        return pieces
    }

    private func studyOverlay(first: Date, count: Int) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(bandPieces(first: first, count: count)) { piece in
                UnevenRoundedRectangle(topLeadingRadius: piece.roundStart ? 6 : 1, bottomLeadingRadius: piece.roundStart ? 6 : 1,
                                       bottomTrailingRadius: piece.roundEnd ? 6 : 1, topTrailingRadius: piece.roundEnd ? 6 : 1)
                    .fill(piece.color)
                    .overlay(
                        Text(piece.title).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 4)
                    )
                    .frame(width: max(0, piece.rect.width), height: piece.rect.height)
                    .offset(x: piece.rect.minX, y: piece.rect.minY)
            }
        }
        .allowsHitTesting(false)
    }

    /// Hold on a day, then drag across days: the range is highlighted, and letting go asks what to add.
    private var rangeGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("monthGrid")))
            .onChanged { value in
                guard case .second(true, let drag?) = value, let d = day(at: drag.location) else { return }
                if dragAnchor == nil {
                    dragAnchor = d
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
                if d != dragCurrent { dragCurrent = d; UISelectionFeedbackGenerator().selectionChanged() }
            }
            .onEnded { _ in
                if let a = dragAnchor, let c = dragCurrent { pickedRange = min(a, c)...max(a, c) }
                dragAnchor = nil
                dragCurrent = nil
            }
    }

    private struct DayLabel { let text: String; let color: Color; let bold: Bool }

    private func dayCell(_ date: Date, number: Int, entries: [CalendarDay]) -> some View {
        let marks = entries.filter { $0.date <= date && date <= $0.last }
        let holiday = marks.contains(where: isHoliday)
        // Personal days first so a birthday is never hidden behind a holiday.
        let ordered = marks.filter { $0.annualID != nil } + marks.filter(isHoliday) + marks.filter { $0.annualID == nil && !isHoliday($0) }
        var labels = ordered.map { DayLabel(text: $0.annualID == nil ? TurkeyCalendar.short($0.title) : $0.title, color: color($0), bold: $0.annualID != nil) }
        labels = board.deadlines.filter { $0.finished == nil && cal.isDate($0.due, inSameDayAs: date) }
            .map { DayLabel(text: "⏳ " + $0.title, color: .red, bold: true) } + labels
        if showPhone {
            labels += phone.events(on: date).map { DayLabel(text: $0.title ?? "", color: Color(cgColor: $0.calendar.cgColor), bold: false) }
        }
        let shown = Array(labels.prefix(2))
        let dayTasks = board.items.filter { !$0.done && occurs($0, on: date) }.sorted { $0.eventTime < $1.eventTime }
        let isSelected = date == selected
        let isToday = cal.isDateInToday(date)
        return Button { board.calendarDate = date } label: {
            VStack(spacing: 2) {
                Text(String(number)).font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isSelected ? Color.black : (holiday ? Color.red : Color.primary))
                    .frame(width: 34, height: 34)
                    .background(isSelected ? accent : Color.clear, in: Circle())
                    .overlay(Circle().stroke(isToday && !isSelected ? accent : Color.clear, lineWidth: 2))
                // The day's tasks sit right under its number, so they never look like the next week's.
                Group {
                    if let first = dayTasks.first {
                        HStack(spacing: 2) {
                            Text((first.kind?.emoji ?? "") + (first.title.split(separator: " ").first.map(String.init) ?? first.title)).lineLimit(1)
                            if dayTasks.count > 1 { Text("+\(dayTasks.count - 1)").fontWeight(.heavy) }
                        }
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(.black)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 14)
                        .background(accent.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                        .padding(.horizontal, 2)
                    } else { Color.clear.frame(height: 14) }
                }
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, label in
                        Text(label.text)
                            .font(.system(size: 10, weight: label.bold ? .bold : .medium))
                            .foregroundStyle(label.color)
                            .lineLimit(shown.count == 1 ? 2 : 1).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                    }
                }.frame(height: 26, alignment: .top)
                // Room for the study bands drawn over the grid, only in weeks that have a topic.
                Color.clear.frame(height: board.studyPlan.blocks(inWeek: StudyPlan.weekStart(date)).isEmpty ? 0 : 34)
            }
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .top)
            .background(Color.primary.opacity(isSelected ? 0.08 : 0.035), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
            .accessibilityLabel(Text(date, format: .dateTime.day().month(.wide).year()))
            .accessibilityValue(Text(labels.map(\.text).joined(separator: ", ")))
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
                            }) { board.askForAlerts(); dismiss() } else { error = board.message }
                        }.disabled(day.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .alert("Bu kayıt ve gelecek tekrarları silinsin mi?", isPresented: $deleting) {
                    Button("Vazgeç", role: .cancel) {}
                    Button("Sil", role: .destructive) {
                        if board.changeCalendar({ prefs in prefs.annual.removeAll { $0.id == day.id } }) { dismiss() }
                        else { error = board.message }
                    }
                }
        }
    }
}
