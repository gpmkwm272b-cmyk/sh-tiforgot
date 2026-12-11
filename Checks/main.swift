import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// Build with Shared/Planning.swift so these checks exercise the production planner.
let now = Date(timeIntervalSince1970: 1_900_000_000)
var repeating = Reminder()
repeating.title = "Beş dakikada bir"
repeating.start = now.addingTimeInterval(60)
repeating.important = true
repeating.minutes = 5

var meeting = Reminder()
meeting.title = "Tasarım toplantısı"
meeting.meeting = true
meeting.meetingAt = now.addingTimeInterval(86_400)
meeting.start = meeting.eventTime.addingTimeInterval(-1800)
meeting.alertAt = meeting.eventTime.addingTimeInterval(-600)

let full = AlertPlan.make([repeating, meeting], now: now)
precondition(full.events.count == 64)
precondition(full.events.prefix(2).map(\.item.id) == [repeating.id, meeting.id])
precondition(full.events[1].date == meeting.alertAt)
precondition(full.missedFirst.isEmpty && full.limitedRepeats == [repeating.title])
precondition(!meeting.active(at: meeting.start.addingTimeInterval(-1)))
precondition(meeting.active(at: meeting.start))

let many = (1...65).map { index -> Reminder in
    var item = Reminder()
    item.title = "Görev \(index)"
    item.start = now.addingTimeInterval(Double(index * 60))
    return item
}
precondition(AlertPlan.make(many, now: now).missedFirst == ["Görev 65"])

repeating.start = now.addingTimeInterval(-600)
repeating.snoozedUntil = now.addingTimeInterval(600)
let snoozed = AlertPlan.make([repeating], now: now)
precondition(snoozed.events.first?.date == repeating.snoozedUntil)
precondition(snoozed.events[1].date == now.addingTimeInterval(900))
repeating.end = now.addingTimeInterval(650)
precondition(AlertPlan.make([repeating], now: now).events.count == 1)
repeating.done = true
repeating.undoUntil = now.addingTimeInterval(15)
precondition(AlertPlan.make([repeating], now: now).events.isEmpty)
precondition(repeating.canUndo(at: now))
precondition(!repeating.canUndo(at: now.addingTimeInterval(15)))

let oldJSON = #"{"id":"00000000-0000-0000-0000-000000000001","title":"Eski kayıt","horizon":"near","start":100,"important":false,"minutes":60,"done":false}"#
let old = try JSONDecoder().decode(Reminder.self, from: Data(oldJSON.utf8))
precondition(old.eventTime == old.start && old.alertTime == old.start)

let invite = Invitation("Yarın 14.00 iptal, 16.00’da görüşelim https://example.com/doc https://example.com/meet")
let calendar = TurkeyCalendar.cal
print("davet saatleri:", invite.dates.map { TurkeyCalendar.formatted($0) }, "gün:", invite.day.map { TurkeyCalendar.formatted($0) } ?? "-", "seçenekler:", invite.dayChoices.map { TurkeyCalendar.formatted($0, includeTime: false) })
precondition(invite.dates.map { calendar.component(.hour, from: $0) } == [14, 16])
precondition(invite.dates.allSatisfy { calendar.isDateInTomorrow($0) })
precondition(invite.links.count == 2)
let dayOnly = Invitation("25.11.2027 https://example.com/14.30")
precondition(dayOnly.day != nil && dayOnly.dates.isEmpty)
let single = Invitation("25.11.2027 saat 14:30")
precondition(single.dates.count == 1 && calendar.component(.minute, from: single.dates[0]) == 30)
print("Bildirim sırası, erteleme, geri alma süresi, eski kayıtlar ve davet seçimleri doğrulandı.")

var preferences = CalendarPreferences()
var birthday = AnnualDay()
birthday.name = "Deniz"
birthday.date = TurkeyCalendar.date(2000, 2, 29)
preferences.annual.append(birthday)
let days2027 = TurkeyCalendar.days(2027, preferences: preferences)
let days2028 = TurkeyCalendar.days(2028, preferences: preferences)
precondition(days2027.first { $0.annualID == birthday.id }?.date == TurkeyCalendar.date(2027, 2, 28))
precondition(days2028.first { $0.annualID == birthday.id }?.date == TurkeyCalendar.date(2028, 2, 29))
let teachers = days2027.first { $0.title == "Öğretmenler Günü" }!
precondition(teachers.alerts(preferences))
preferences.overrides[teachers.preferenceKey] = false
precondition(!teachers.alerts(preferences))
precondition(TurkeyCalendar.days(2027, preferences: preferences).contains { $0.title == teachers.title })
precondition(!days2027.contains { $0.title.contains("Haftası") })
precondition(TurkeyCalendar.short("Atatürk’ü Anma Günü") == "Atatürk" && TurkeyCalendar.short("Miraç Kandili") == "Miraç K.")
let newYear = TurkeyCalendar.date(2027, 1, 1)
let previous = calendar.dateComponents([.year, .month, .day, .hour], from: TurkeyCalendar.alertTime(for: newYear))
precondition(previous.year == 2026 && previous.month == 12 && previous.day == 31 && previous.hour == 9)
precondition(days2027.first { $0.title == "Anneler Günü" }?.date == TurkeyCalendar.date(2027, 5, 9))
precondition(days2027.first { $0.title == "Ramazan Bayramı · 1. gün" }?.date == TurkeyCalendar.date(2027, 3, 9))
precondition(days2027.first { $0.title == "Kurban Bayramı arifesi" }?.kind.hasPrefix("Yarım gün") == true)
print("Takvim görünürlüğü, paylaşım tercihleri, yıllık günler ve bir gün önceki uyarı doğrulandı.")

let base = TurkeyCalendar.cal.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 12))!
let q1 = QuickParse("yarın 15.00 dişçi", now: base)
precondition(q1.title == "dişçi" && calendar.component(.day, from: q1.date!) == 11 && calendar.component(.hour, from: q1.date!) == 15)
let q2 = QuickParse("30 dk sonra çamaşır", now: base)
precondition(q2.title == "çamaşır" && q2.date == base.addingTimeInterval(1800))
let q3 = QuickParse("Annemi ara saat 9'da", now: base)
precondition(q3.title == "Annemi ara" && calendar.component(.day, from: q3.date!) == 10 && calendar.component(.hour, from: q3.date!) == 21)
let q4 = QuickParse("süt al", now: base)
precondition(q4.title == "süt al" && q4.date == nil)
let q5 = QuickParse("cuma 9:30 toplantı", now: base)
precondition(q5.title == "toplantı" && calendar.component(.weekday, from: q5.date!) == 6 && calendar.component(.minute, from: q5.date!) == 30)
var daily = Reminder(); daily.title = "İlaç"; daily.start = base.addingTimeInterval(-3600); daily.repeats = .daily
let nextDaily = daily.advanced(after: base)!
precondition(nextDaily.start == daily.start.addingTimeInterval(86_400) && !nextDaily.done)
print("Hızlı yazım ve tekrarlayan görevler doğrulandı.")
var every3 = Reminder(); every3.title = "Bitki sula"; every3.start = base.addingTimeInterval(-3600); every3.repeats = .everyDays; every3.repeatDays = 3
precondition(every3.advanced(after: base)!.start == every3.start.addingTimeInterval(3 * 86_400))
precondition(every3.repeatTitle == "3 günde bir")
print("Birkaç günde bir tekrar doğrulandı.")
var twice = Reminder(); twice.title = "İlaç"; twice.repeats = .daily; twice.times = [8 * 60, 22 * 60]
twice.start = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: base)!
let evening = twice.advanced(after: base)!
precondition(calendar.component(.hour, from: evening.start) == 22 && calendar.isDate(evening.start, inSameDayAs: base))
let nextMorning = evening.advanced(after: evening.start)!
precondition(calendar.component(.hour, from: nextMorning.start) == 8 && nextMorning.start > evening.start)
twice.doneLog = [base, base.addingTimeInterval(-86_400), base.addingTimeInterval(-86_400 * 10)]
precondition(twice.doneDays(now: base) == 2)
print("Günde birden fazla saatli rutinler doğrulandı.")
var thesis = Deadline(); thesis.title = "Tez"; thesis.due = calendar.date(byAdding: .day, value: 10, to: base)!
thesis.steps = [Deadline.Step(title: "Taslak", due: calendar.date(byAdding: .day, value: 5, to: base)!, done: false), Deadline.Step(title: "Kaynakça", done: true)]
precondition(thesis.daysLeft(now: base) == 10 && thesis.progress == 0.5)
precondition(thesis.alertDates(now: base).count == 5)
print("Son tarihler doğrulandı.")
func hm(_ d: Date?) -> String { d.map { String(format: "%d/%02d:%02d", calendar.component(.day, from: $0), calendar.component(.hour, from: $0), calendar.component(.minute, from: $0)) } ?? "-" }
// base = 10 March 2027 12:00
let c1 = QuickParse("yarın saat 7 alarm", now: base)
precondition(c1.isAlarm && hm(c1.date) == "11/07:00" && c1.title.isEmpty, "c1 \(hm(c1.date)) \(c1.title)")
let c2 = QuickParse("yarın 8 elma", now: base)
precondition(hm(c2.date) == "11/08:00" && c2.title == "elma", "c2 \(hm(c2.date)) \(c2.title)")
let c3 = QuickParse("akşam 9 spor, sabitle", now: base)
precondition(c3.pinned && hm(c3.date) == "10/21:00" && c3.title == "spor", "c3 \(hm(c3.date)) \(c3.title)")
let c4 = QuickParse("her gün 22.00 cilt bakımı önemli", now: base)
precondition(c4.repeats == .daily && c4.important && hm(c4.date) == "10/22:00" && c4.title == "cilt bakımı", "c4 \(hm(c4.date)) \(c4.title)")
let c5 = QuickParse("saat 7 annemi ara", now: base)
precondition(hm(c5.date) == "10/19:00" && c5.title == "annemi ara", "c5 \(hm(c5.date)) \(c5.title)")
let c6 = QuickParse("sabah 7.30 koşu", now: base)
precondition(hm(c6.date) == "11/07:30" && c6.title == "koşu", "c6 \(hm(c6.date)) \(c6.title)")
let c7 = QuickParse("yarın 3 toplantı", now: base)
precondition(hm(c7.date) == "11/15:00", "c7 \(hm(c7.date))")
let c8 = QuickParse("2 elma al", now: base)
precondition(c8.date == nil && c8.title == "2 elma al", "c8 \(hm(c8.date)) \(c8.title)")
let c9 = QuickParse("cuma akşam sinema", now: base)
precondition(hm(c9.date) == "12/19:00" && c9.title == "sinema", "c9 \(hm(c9.date)) \(c9.title)")
print("Komut ayrıştırma doğrulandı.")
let d1 = QuickParse("yarın elma 8", now: base)
precondition(hm(d1.date) == "11/08:00" && d1.title == "elma", "d1 \(hm(d1.date)) \(d1.title)")
let d2 = QuickParse("elma yarın 8", now: base)
precondition(hm(d2.date) == "11/08:00" && d2.title == "elma", "d2 \(hm(d2.date)) \(d2.title)")
let d3 = QuickParse("spor sabitle akşam 9", now: base)
precondition(d3.pinned && hm(d3.date) == "10/21:00" && d3.title == "spor", "d3 \(hm(d3.date)) \(d3.title)")
let d4 = QuickParse("alarm 7 yarın", now: base)
precondition(d4.isAlarm && hm(d4.date) == "11/07:00", "d4 \(hm(d4.date))")
let d5 = QuickParse("yarın 2 kg elma al akşam", now: base)
precondition(hm(d5.date) == "11/19:00" && d5.title == "2 kg elma al", "d5 \(hm(d5.date)) \(d5.title)")
print("Sıra bağımsız komutlar doğrulandı.")
let e1 = QuickParse("11.30 dişçi", now: base)
precondition(hm(e1.date) == "11/11:30" && e1.title == "dişçi", "e1 \(hm(e1.date)) \(e1.title)")
let e2 = QuickParse("ilaç 23.30", now: base)
precondition(hm(e2.date) == "10/23:30", "e2 \(hm(e2.date))")
let e3 = QuickParse("05.30 koşu", now: base)
precondition(hm(e3.date) == "11/05:30", "e3 \(hm(e3.date))")
let e4 = QuickParse("14.15 toplantı", now: base)
precondition(hm(e4.date) == "10/14:15", "e4 \(hm(e4.date))")
print("Yazılı saatler gündüz olarak doğrulandı.")
var cyc = CycleLog()
let jan1 = TurkeyCalendar.date(2027, 1, 1)
cyc.periods = (0..<6).map { CycleLog.Period(start: calendar.date(byAdding: .day, value: $0 * 28, to: jan1)!, end: calendar.date(byAdding: .day, value: $0 * 28 + 4, to: jan1)!) }
let pr = CyclePrediction(cyc, now: calendar.date(byAdding: .day, value: 150, to: jan1)!)
precondition(Int(pr.averageCycle.rounded()) == 28 && pr.regular && pr.confidence == "Yüksek", "cycle \(pr.averageCycle) \(pr.spread)")
precondition(pr.nextStarts.first == calendar.date(byAdding: .day, value: 168, to: jan1), "next \(String(describing: pr.nextStarts.first))")
let ov = calendar.date(byAdding: .day, value: 154, to: jan1)!
precondition(pr.fertility(ov) == .peak && pr.fertility(calendar.date(byAdding: .day, value: 4, to: ov)!) == .low)
precondition(pr.isPredictedPeriod(calendar.date(byAdding: .day, value: 170, to: jan1)!))
var irr = CycleLog()
var dayOffset = 0
for len in [26, 33, 29, 36, 27] { irr.periods.append(CycleLog.Period(start: calendar.date(byAdding: .day, value: dayOffset, to: jan1)!)); dayOffset += len }
irr.periods.append(CycleLog.Period(start: calendar.date(byAdding: .day, value: dayOffset, to: jan1)!))
let ip = CyclePrediction(irr, now: calendar.date(byAdding: .day, value: dayOffset + 5, to: jan1)!)
precondition(!ip.regular && ip.window >= 3 && ip.confidence != "Yüksek", "irregular \(ip.spread) \(ip.window)")
print("Döngü tahmini doğrulandı.")

// Day logs, PMS patterns and deviations.
let c0 = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!
func cd(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: c0)! }
var dayLog = CycleLog()
dayLog.setDay(.init(date: cd(0), flow: .medium), now: cd(40))
dayLog.setDay(.init(date: cd(1), flow: .heavy), now: cd(40))
dayLog.setDay(.init(date: cd(2), flow: .light), now: cd(40))
dayLog.setDay(.init(date: cd(10), flow: .spotting), now: cd(40))
precondition(dayLog.periods.count == 1 && dayLog.periods[0].start == cd(0) && dayLog.periods[0].end == cd(2), "days→period \(dayLog.periods)")
precondition(dayLog.day(cd(1))?.flow == .heavy && dayLog.days?.count == 4)
dayLog.setDay(.init(date: cd(10)), now: cd(40))
precondition(dayLog.days?.count == 3, "empty entry removes the day")

var pmsLog = CycleLog()
pmsLog.periods = [0, 28, 56].map { CycleLog.Period(start: cd($0), end: cd($0 + 4)) }
pmsLog.days = [CycleLog.DayLog(date: cd(26), symptoms: [.headache]), CycleLog.DayLog(date: cd(54), symptoms: [.headache, .acne])]
let pmsFound = CycleInsights(pmsLog, now: cd(60))
precondition(pmsFound.pms.map(\.symptom) == [.headache] && pmsFound.pms[0].lead == 2 && pmsFound.pms[0].cycles == 2, "pms \(pmsFound.pms)")
precondition(pmsFound.deviations.isEmpty, "regular log has no deviations \(pmsFound.deviations)")
precondition(pmsFound.pmsWindow(before: cd(84))?.from == cd(82))

var longLog = CycleLog()
longLog.periods = [CycleLog.Period(start: cd(0), end: cd(10)), CycleLog.Period(start: cd(30), end: cd(40))]
precondition(CycleInsights(longLog, now: cd(45)).deviations == [.prolonged])
longLog.factor = .hormonal
precondition(CycleInsights(longLog, now: cd(45)).deviations.isEmpty && !longLog.showsFertility && longLog.predictsPeriods)
var irregularLog = CycleLog()
irregularLog.periods = [0, 20, 60, 80].map { CycleLog.Period(start: cd($0), end: cd($0 + 4)) }
precondition(CycleInsights(irregularLog, now: cd(85)).deviations.contains(.irregular))
var rareLog = CycleLog()
rareLog.periods = [0, 200].map { CycleLog.Period(start: cd($0), end: cd($0 + 4)) }
precondition(CycleInsights(rareLog, now: cd(210)).deviations.contains(.infrequent))
let oldCycleJSON = #"{"enabled":true,"forPartner":false,"faceID":false,"periods":[]}"#
precondition((try? JSONDecoder().decode(CycleLog.self, from: Data(oldCycleJSON.utf8)))?.enabled == true, "old cycle logs still load")
print("Günlük kayıt, PMS örüntüleri ve sapma uyarıları doğrulandı.")

// Untimed routines: pinned all day, no timed alert unless important; a missed day moves to today.
var vitamin = Reminder(); vitamin.title = "Vitamin"; vitamin.repeats = .daily; vitamin.allDay = true; vitamin.pinned = true
vitamin.start = calendar.startOfDay(for: base)
precondition(AlertPlan.make([vitamin], now: base).events.isEmpty, "untimed routine sends no alert")
vitamin.important = true; vitamin.minutes = 30
vitamin.alertAt = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: vitamin.start)
precondition(!AlertPlan.make([vitamin], now: base).events.isEmpty, "important untimed routine nags")
vitamin.important = false
var lateVitamin = vitamin; lateVitamin.start = calendar.date(byAdding: .day, value: -1, to: vitamin.start)!
precondition(lateVitamin.advanced(after: base)?.start == vitamin.start, "missed untimed routine is due today")
precondition(vitamin.advanced(after: base)?.start == calendar.date(byAdding: .day, value: 1, to: vitamin.start), "done today moves to tomorrow")
var prefs8 = CalendarPreferences(); prefs8.dayStart = 8 * 60
precondition(calendar.component(.hour, from: vitamin.allDayStart(prefs8)) == 8)
print("Saatsiz rutinler doğrulandı.")

// Exit check: phone is always ticked, ticks reset each day.
var exitCheck = ExitCheck()
precondition(exitCheck.isChecked(ExitCheck.phone, now: base) && !exitCheck.isChecked("Anahtar", now: base))
exitCheck.toggle("Anahtar", now: base)
precondition(exitCheck.isChecked("Anahtar", now: base))
precondition(!exitCheck.isChecked("Anahtar", now: calendar.date(byAdding: .day, value: 1, to: base)!), "ticks reset next day")
print("Çıkış kontrolü doğrulandı.")

// YGWB workout parsing.
let program = WorkoutText.parse("Push günü:\nBench press 4x10 90 sn\n- Squat 3x8 - 2 dk dinlenme\nPlank 3x45 sn 1 dk\nŞınav", defaultRest: 60)
precondition(program.map(\.name) == ["Bench press", "Squat", "Plank", "Şınav"], "names \(program.map(\.name))")
precondition(program.map(\.sets) == [4, 3, 3, 3] && program.map(\.rest) == [90, 120, 60, 60], "sets/rest \(program.map(\.sets)) \(program.map(\.rest))")
precondition(program[2].reps == "45 sn" && program[0].reps == "10", "reps \(program.map(\.reps))")
precondition(WorkoutText.restTitle(90) == "1,5 dk" && WorkoutText.restTitle(45) == "45 sn")
print("YGWB program okuma doğrulandı.")
precondition(stableHash("Anahtar,Cüzdan") == stableHash("Anahtar,Cüzdan") && stableHash("a") != stableHash("b"))

// Both directions: bleeding logged then taken back.
var undoLog = CycleLog()
undoLog.setDay(.init(date: cd(0), flow: .medium), now: cd(40))
precondition(undoLog.periods.count == 1)
undoLog.setDay(.init(date: cd(0)), now: cd(40))
precondition(undoLog.periods.isEmpty && (undoLog.days ?? []).isEmpty, "one-day period removed when bleeding is taken back")
for d in 0...3 { undoLog.setDay(.init(date: cd(d), flow: .light), now: cd(40)) }
precondition(undoLog.periods.count == 1 && undoLog.periods[0].end == cd(3))
undoLog.setDay(.init(date: cd(3)), now: cd(40))
precondition(undoLog.periods[0].end == cd(2), "last day taken back shortens the period")
undoLog.setDay(.init(date: cd(0), flow: .spotting), now: cd(40))
precondition(undoLog.periods[0].start == cd(1), "first day turned into spotting shortens the period")
undoLog.setDay(.init(date: cd(1), symptoms: [.cramps]), now: cd(40))
precondition(undoLog.periods.count == 1, "a middle day keeps the period")
// Today's ongoing period taken back.
var todayLog = CycleLog()
todayLog.setDay(.init(date: cd(5), flow: .heavy), now: cd(5))
precondition(todayLog.periods.count == 1 && todayLog.periods[0].end == nil)
todayLog.setDay(.init(date: cd(5)), now: cd(5))
precondition(todayLog.periods.isEmpty, "ongoing period started today is removed")
// Exit check: items added and removed.
var exitBoth = ExitCheck()
exitBoth.items.append("Kulaklık"); exitBoth.toggle("Kulaklık", now: base)
exitBoth.items.removeAll { $0 == "Kulaklık" }
precondition(!exitBoth.items.contains("Kulaklık") && exitBoth.isChecked(ExitCheck.phone, now: base))
// Old saved exit settings without the newer field still load.
let oldExit = try JSONEncoder().encode(ExitCheck())
precondition((try? JSONDecoder().decode(ExitCheck.self, from: oldExit)) != nil)
print("İki yönlü kayıt ve geri alma doğrulandı.")
// Fertility shows a gradient: lighter days either side of the fertile window.
precondition(pr.fertility(calendar.date(byAdding: .day, value: -7, to: ov)!) == .medium && pr.fertility(calendar.date(byAdding: .day, value: 2, to: ov)!) == .medium)
precondition(pr.fertility(calendar.date(byAdding: .day, value: -4, to: ov)!) == .high && pr.fertility(calendar.date(byAdding: .day, value: -12, to: ov)!) == .low)
print("Doğurganlık tonları doğrulandı.")


// Çalışma programı: days and ranges, weeks start on Monday.
let wednesday = TurkeyCalendar.date(2027, 3, 10)   // a Wednesday
precondition(calendar.component(.weekday, from: StudyPlan.weekStart(wednesday)) == 2, "week starts Monday")
precondition(StudyPlan.weekStart(wednesday) == TurkeyCalendar.date(2027, 3, 8))
var plan = StudyPlan()
plan.set(StudyBlock(start: TurkeyCalendar.date(2027, 3, 8), end: TurkeyCalendar.date(2027, 3, 12), topic: "Antibiyotikler",
                    items: [.init(title: "Beta-laktamlar"), .init(title: "Makrolidler", done: true)]))
plan.set(StudyBlock(start: TurkeyCalendar.date(2027, 3, 13), end: TurkeyCalendar.date(2027, 3, 13), topic: "Tekrar"))
precondition(plan.blocks(on: wednesday).map(\.topic) == ["Antibiyotikler"])
precondition(plan.blocks(on: TurkeyCalendar.date(2027, 3, 13)).map(\.topic) == ["Tekrar"] && plan.blocks[1].isSingleDay)
precondition(plan.blocks(inWeek: TurkeyCalendar.date(2027, 3, 8)).count == 2 && plan.blocks(inWeek: TurkeyCalendar.date(2027, 3, 15)).isEmpty)
precondition(plan.blocks[0].progress == 0.5)
var emptied = plan.blocks[1]; emptied.topic = ""
plan.set(emptied)
precondition(plan.blocks.count == 1, "emptied block removed")
var backwards = plan.blocks[0]; backwards.end = TurkeyCalendar.date(2027, 3, 1)
plan.set(backwards)
precondition(plan.blocks[0].end == plan.blocks[0].start, "end never before start")
plan.examDate = TurkeyCalendar.date(2027, 3, 20)
precondition(plan.daysToExam(now: wednesday) == 10)

// Reading a written schedule.
let dec = TurkeyCalendar.date(2026, 12, 20)
let read1 = StudyText.parse("1-5 ocak farma, 6-10 ocak mikrop\n12.01-18.01 Patoloji\n15 Ocak Biyokimya\nDahiliye: 28 Şubat - 3 Mart\nNot satırı", now: dec)
precondition(read1.map(\.topic) == ["farma", "mikrop", "Patoloji", "Biyokimya", "Dahiliye"], "topics \(read1.map(\.topic))")
precondition(read1[0].start == TurkeyCalendar.date(2027, 1, 1) && read1[0].end == TurkeyCalendar.date(2027, 1, 5), "January in December means next year")
precondition(read1[1].start == TurkeyCalendar.date(2027, 1, 6) && read1[1].end == TurkeyCalendar.date(2027, 1, 10))
precondition(read1[2].start == TurkeyCalendar.date(2027, 1, 12) && read1[2].end == TurkeyCalendar.date(2027, 1, 18))
precondition(read1[3].isSingleDay && read1[3].start == TurkeyCalendar.date(2027, 1, 15))
precondition(read1[4].start == TurkeyCalendar.date(2027, 2, 28) && read1[4].end == TurkeyCalendar.date(2027, 3, 3))
let read2 = StudyText.parse("6 – 10 Oca: Mikrobiyoloji • 11-17 Ocak Anatomi", now: dec)
precondition(read2.map(\.topic) == ["Mikrobiyoloji", "Anatomi"], "short month and separators \(read2.map(\.topic))")
print("Çalışma programı ve yazılı plan okuma doğrulandı.")

// Ongoing period: the card shows its end, not the next start; a period marked over shows the next.
var running = CycleLog()
running.periods = [.init(start: TurkeyCalendar.date(2027, 1, 1), end: TurkeyCalendar.date(2027, 1, 4)),
                   .init(start: TurkeyCalendar.date(2027, 1, 29), end: nil)]
let day2 = TurkeyCalendar.cal.date(byAdding: .hour, value: 12, to: TurkeyCalendar.date(2027, 1, 30))!
let runP = CyclePrediction(running, now: day2)
precondition(runP.ongoing(running, now: day2).map { $0.day == 2 && $0.left == 2 } == true, "4-day average, day 2")
precondition(runP.headline(running, now: day2)?.title == "Regl · 2. gün")
running.periods[1].end = day2
precondition(CyclePrediction(running, now: day2).headline(running, now: day2)?.title.hasPrefix("Regl ~") == true)
// An open period left unmarked does not swallow next month's bleeding.
var forgotten = CycleLog()
forgotten.periods = [.init(start: TurkeyCalendar.date(2027, 1, 1), end: nil)]
let feb = TurkeyCalendar.date(2027, 1, 29)
forgotten.markBleeding(feb, now: feb)
precondition(forgotten.periods.count == 2 && forgotten.periods[0].end != nil, "new period after a forgotten one")
print("Süren regl ve unutulan bitiş doğrulandı.")
var stale = CycleLog()
stale.periods = [.init(start: TurkeyCalendar.date(2027, 1, 1), end: nil)]
stale.closeForgotten(before: TurkeyCalendar.date(2027, 1, 10))
precondition(stale.periods[0].end == nil, "day 10 still open")
stale.closeForgotten(before: TurkeyCalendar.date(2027, 1, 20))
precondition(stale.periods[0].end == TurkeyCalendar.date(2027, 1, 5), "closed at the usual 5 days")
print("Unutulan açık regl kapanışı doğrulandı.")

// Study pages: a total is spread over the days left; a short day moves the rest on; a daily target stays fixed.
var farma = StudyBlock(start: TurkeyCalendar.date(2027, 1, 1), end: TurkeyCalendar.date(2027, 1, 5), topic: "Farma")
farma.pages = 250
let pageDay1 = TurkeyCalendar.date(2027, 1, 1), pageDay2 = TurkeyCalendar.date(2027, 1, 2)
precondition(farma.target(on: pageDay1, today: pageDay1) == 50)
farma.addRead(30, on: pageDay1)
precondition(farma.target(on: pageDay2, today: pageDay2) == 55, "220 left over 4 days")
precondition(farma.readTotal == 30 && farma.read(on: pageDay1) == 30)
farma.addRead(-40, on: pageDay1)
precondition(farma.pagesRead == nil, "never below zero")
var dailyFarma = farma; dailyFarma.pages = nil; dailyFarma.dailyPages = 40
precondition(dailyFarma.target(on: pageDay2, today: pageDay1) == 40 && dailyFarma.pageGoal == 200)
let paged = StudyText.parse("1-5 ocak farma 250 sayfa", now: TurkeyCalendar.date(2026, 12, 20))
precondition(paged.first?.topic == "farma" && paged.first?.pages == 250, "pages read from text")
print("Çalışma programı sayfa hedefleri doğrulandı.")
