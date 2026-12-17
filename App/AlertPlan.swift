import Foundation
import UserNotifications
import CoreLocation

enum AlertAction {
    static let done = "complete"
    static let snooze = "snooze10"
    static let snoozeHour = "snooze60"
    static let snoozeEvening = "snoozeEvening"
    static let snoozeMorning = "snoozeMorning"
    static let join = "join"
    static let task = "task.actions"
    static let meeting = "meeting.actions"

    /// When a snooze action should ring again, or nil for other actions.
    static func snoozeDate(_ action: String, now: Date = .now) -> Date? {
        let cal = TurkeyCalendar.cal
        switch action {
        case snooze: return now.addingTimeInterval(600)
        case snoozeHour: return now.addingTimeInterval(3600)
        case snoozeEvening: return cal.nextDate(after: now, matching: DateComponents(hour: 20, minute: 0), matchingPolicy: .nextTime)
        case snoozeMorning:
            let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
            return cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow)
        default: return nil
        }
    }

    static func register() {
        let complete = UNNotificationAction(identifier: done, title: "Yapıldı", options: [], icon: .init(systemImageName: "checkmark"))
        let later = UNNotificationAction(identifier: snooze, title: "10 dk sonra", options: [], icon: .init(systemImageName: "clock"))
        let hour = UNNotificationAction(identifier: snoozeHour, title: "1 saat sonra", options: [], icon: .init(systemImageName: "clock.arrow.circlepath"))
        let evening = UNNotificationAction(identifier: snoozeEvening, title: "Akşam 20.00", options: [], icon: .init(systemImageName: "moon"))
        let morning = UNNotificationAction(identifier: snoozeMorning, title: "Yarın sabah 09.00", options: [], icon: .init(systemImageName: "sunrise"))
        let open = UNNotificationAction(identifier: join, title: "Katıl", options: [.foreground], icon: .init(systemImageName: "video"))
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: task, actions: [complete, later, hour, evening, morning], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: meeting, actions: [open, complete, later, hour], intentIdentifiers: [], options: [])
        ])
    }
}

/// Arrive/leave reminders. iOS watches at most 20 places per app.
struct PlaceNotice {
    let item: Reminder
    let place: Place
    var leave: Bool { item.onLeave ?? false }
    var key: String {
        ["place", item.id.uuidString, place.id.uuidString, String(place.latitude), String(place.longitude),
         leave ? "leave" : "arrive", item.repeats == nil ? "once" : "always", item.title].joined(separator: "|")
    }

    static func all(_ items: [Reminder], now: Date) -> [PlaceNotice] {
        Array(items.filter { !$0.done && $0.place != nil && ($0.end ?? .distantFuture) > now }
            .compactMap { item in item.place.map { PlaceNotice(item: item, place: $0) } }.prefix(20))
    }

    func request() -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = (item.kind.map { $0.emoji + " " } ?? "") + item.title
        content.body = (leave ? "\(place.name) konumundan ayrıldın" : "\(place.name) konumuna vardın")
        content.categoryIdentifier = AlertAction.task
        content.sound = .default
        content.userInfo = ["task": item.id.uuidString]
        let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
                                      radius: place.radius, identifier: key)
        region.notifyOnEntry = !leave
        region.notifyOnExit = leave
        return UNNotificationRequest(identifier: key, content: content,
                                     trigger: UNLocationNotificationTrigger(region: region, repeats: item.repeats != nil))
    }
}
/// A reminder attached to a note list; the notification shows the list itself.
struct NoteNotice {
    let note: NoteList
    var key: String {
        var parts = ["note", note.id.uuidString, note.title, stableHash(note.body)]
        if let at = note.remindAt { parts.append(String(Int(at.timeIntervalSince1970))) }
        if let place = note.place { parts += [place.id.uuidString, (note.onLeave ?? false) ? "leave" : "arrive"] }
        return parts.joined(separator: "|")
    }

    static func all(now: Date) -> [NoteNotice] {
        ((try? NoteStore.read()) ?? []).filter { ($0.remindAt ?? .distantPast) > now || $0.place != nil }.map(NoteNotice.init)
    }

    func request() -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "📝 " + (note.title.isEmpty ? "Listen" : note.title)
        content.body = note.body.isEmpty ? "Listeni kontrol et." : note.body
        content.sound = .default
        content.userInfo = ["note": note.id.uuidString]
        let trigger: UNNotificationTrigger
        if let place = note.place {
            let leave = note.onLeave ?? false
            let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
                                          radius: place.radius, identifier: key)
            region.notifyOnEntry = !leave
            region.notifyOnExit = leave
            trigger = UNLocationNotificationTrigger(region: region, repeats: true)
        } else {
            var when = TurkeyCalendar.cal.dateComponents([.year, .month, .day, .hour, .minute], from: note.remindAt ?? .now)
            when.timeZone = TurkeyCalendar.cal.timeZone
            trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
        }
        return UNNotificationRequest(identifier: key, content: content, trigger: trigger)
    }
}

extension AlertPlan.Event {
    func request() -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = (item.kind.map { $0.emoji + " " } ?? "") + item.title
        content.body = item.meeting == true ? "Toplantı · " + TurkeyCalendar.formatted(item.eventTime) : (item.steps ?? item.repeatTitle ?? item.horizon.title)
        content.categoryIdentifier = item.link == nil ? AlertAction.task : AlertAction.meeting
        content.sound = .default
        content.userInfo = ["task": item.id.uuidString]
        let delay = repeating ? Double(item.minutes * 60) : max(1, date.timeIntervalSinceNow)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: repeating)
        return UNNotificationRequest(identifier: key, content: content, trigger: trigger)
    }
}

struct DayNotice {
    let day: Date
    let fire: Date
    let titles: [String]
    let hasPublicDay: Bool
    var lead = 1
    var morning = false
    var heading: String?
    var bodyText: String?
    var key: String { (heading != nil ? "custom|" : (morning ? "morning|" : "day|")) + "\(Int(day.timeIntervalSince1970))|\(lead)|" + titles.joined(separator: "|") }

    /// A 08.00 summary of the day's meetings, for the next two weeks.
    static func mornings(items: [Reminder], now: Date) -> [DayNotice] {
        let cal = TurkeyCalendar.cal
        let horizon = now.addingTimeInterval(14 * 86_400)
        let meetings = items.filter { $0.meeting == true && !$0.done && $0.eventTime > now && $0.eventTime < horizon }
        return Dictionary(grouping: meetings, by: { cal.startOfDay(for: $0.eventTime) }).compactMap { day, group in
            let fire = cal.date(bySettingHour: 8, minute: 0, second: 0, of: day)!
            guard fire > now else { return nil }
            let lines = group.sorted { $0.eventTime < $1.eventTime }.map {
                $0.eventTime.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute()) + " " + $0.title
            }
            return DayNotice(day: day, fire: fire, titles: lines, hasPublicDay: false, morning: true)
        }
    }

    /// Sunday 20.00 overview of the coming Monday–Sunday.
    static func weekly(items: [Reminder], preferences: CalendarPreferences, now: Date) -> [DayNotice] {
        let cal = TurkeyCalendar.cal
        guard let fire = cal.nextDate(after: now, matching: DateComponents(hour: 20, minute: 0, weekday: 1), matchingPolicy: .nextTime) else { return [] }
        let start = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: fire))!
        let end = cal.date(byAdding: .day, value: 7, to: start)!
        let inWeek = { (d: Date) in d >= start && d < end }
        let open = items.filter { !$0.done && $0.horizon == .near && $0.place == nil }
        let meetings = open.filter { $0.meeting == true && inWeek($0.eventTime) }
        let tasks = open.filter { $0.meeting != true && $0.repeats == nil && inWeek($0.eventTime) }
        let years = Set([cal.component(.year, from: start), cal.component(.year, from: end)])
        let days = years.flatMap { TurkeyCalendar.days($0, preferences: preferences) }.filter { inWeek($0.date) }
        var lines: [String] = []
        if !meetings.isEmpty { lines.append("📅 \(meetings.count) toplantı") }
        if !tasks.isEmpty { lines.append("✅ \(tasks.count) planlı iş") }
        let personal = days.filter { $0.annualID != nil }
        if !personal.isEmpty {
            lines.append("🎂 " + personal.map { $0.title + " (" + $0.date.formatted(.dateTime.weekday(.abbreviated)) + ")" }.joined(separator: ", "))
        }
        let holidays = days.filter { $0.annualID == nil && $0.kind == "Resmî tatil" }
        if !holidays.isEmpty { lines.append("🏖 " + Set(holidays.map { TurkeyCalendar.short($0.title) }).sorted().joined(separator: ", ")) }
        let body = lines.isEmpty ? "Takvimin boş görünüyor, keyfine bak." : lines.joined(separator: "\n")
        return [DayNotice(day: start, fire: fire, titles: [body], hasPublicDay: false, heading: "Haftaya bakış", bodyText: body)]
    }

    static func upcoming(preferences: CalendarPreferences, now: Date, items: [Reminder] = []) -> [DayNotice] {
        upcomingDays(preferences: preferences, now: now).merged(with: mornings(items: items, now: now) + weekly(items: items, preferences: preferences, now: now))
    }

    static func upcomingDays(preferences: CalendarPreferences, now: Date) -> [DayNotice] {
        let year = TurkeyCalendar.cal.component(.year, from: now)
        let entries = (year...(year + 2)).flatMap { TurkeyCalendar.days($0, preferences: preferences) }
        // Personal yearly days get a heads-up two days ahead as well as the day before.
        let pairs = entries.filter { $0.alerts(preferences) }.flatMap { entry in
            (entry.annualID == nil ? [1] : [2, 1]).map { (entry: entry, lead: $0) }
        }.filter { TurkeyCalendar.alertTime(for: $0.entry.date, lead: $0.lead) > now }
        return Dictionary(grouping: pairs, by: { "\($0.entry.date.timeIntervalSince1970)|\($0.lead)" }).values.map { group in
            let first = group[0]
            return DayNotice(day: first.entry.date, fire: TurkeyCalendar.alertTime(for: first.entry.date, lead: first.lead),
                             titles: group.map(\.entry.title).sorted(), hasPublicDay: group.contains { $0.entry.annualID == nil }, lead: first.lead)
        }.sorted { $0.fire < $1.fire }
    }

    func request() -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        if let heading {
            content.title = heading
            content.body = bodyText ?? ""
        } else if morning {
            content.title = titles.count == 1 ? "Bugün 1 toplantın var" : "Bugün \(titles.count) toplantın var"
            content.body = titles.joined(separator: "\n")
        } else {
            content.title = (lead == 1 ? "Yarın · " : "\(lead) gün sonra · ") + titles.joined(separator: " · ")
            content.body = hasPublicDay ? "Paylaşımını hazırlamak için hatırlatma" : "Yıllık özel gün hatırlatması"
        }
        content.sound = .default
        content.userInfo = ["calendarDay": day.timeIntervalSince1970]
        var when = TurkeyCalendar.cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        when.calendar = TurkeyCalendar.cal
        when.timeZone = TurkeyCalendar.cal.timeZone
        return UNNotificationRequest(identifier: key, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
    }
}

extension AlertPlan {
    // Both processes reconcile from the archive. Repeat if a concurrent save
    // changed it while Notification Center was applying this snapshot.
    static func synchronize() async throws -> String? {
        let center = UNUserNotificationCenter.current()
        AlertAction.register()
        while true {
            let items = try Archive.read()
            let now = Date()
            let preferences = try CalendarPreferences.read()
            let upcoming = DayNotice.upcoming(preferences: preferences, now: now, items: items)
            let placesAll = PlaceNotice.all(items, now: now)
            let noteNoticesAll = NoteNotice.all(now: now)
            let cycleRequests: [UNNotificationRequest] = {
                let log = CycleStore.read()
                guard log.enabled, log.predictsPeriods, let next = CyclePrediction(log, now: now).nextStarts.first else { return [] }
                let cal = TurkeyCalendar.cal
                var out: [UNNotificationRequest] = []
                func add(_ day: Date, _ title: String, _ body: String, _ tag: String) {
                    guard let at = cal.date(bySettingHour: 9, minute: 0, second: 0, of: day), at > now else { return }
                    let content = UNMutableNotificationContent()
                    // With the Face ID lock on, keep the lock screen discreet.
                    content.title = log.faceID ? (log.forPartner ? "🧛 Hatırlatma" : "🌸 Hatırlatma") : title
                    content.body = log.faceID ? "Takviminde bir hatırlatma var." : body
                    content.sound = .default
                    var when = cal.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                    when.timeZone = cal.timeZone
                    out.append(UNNotificationRequest(identifier: "cycle|\(tag)|\(Int(at.timeIntervalSince1970))", content: content,
                                                     trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
                }
                if log.forPartner {
                    add(cal.date(byAdding: .day, value: -2, to: next)!, "🍫💐 Çikolata ve çiçek zamanı", "Partnerinin regli 2 gün içinde bekleniyor. Sıcak su torbası ve sevdiği atıştırmalık hazır olsun.", "before")
                } else {
                    add(cal.date(byAdding: .day, value: -2, to: next)!, "🌸 Regl yaklaşıyor", "2 gün içinde bekleniyor. Çantana ped/tampon koymayı unutma.", "before")
                    add(cal.date(byAdding: .day, value: 3, to: next)!, "🌸 Regl başladı mı?", "Tahmin edilen günden 3 gün geçti. Başladıysa kaydetmeyi unutma.", "late")
                    // Heads-up for the symptoms that usually come before the period.
                    let insights = CycleInsights(log, now: now)
                    if let window = insights.pmsWindow(before: next) {
                        let names = insights.pms.prefix(3).map { $0.symptom.title.lowercased() }.joined(separator: ", ")
                        add(window.from, "🌸 PMS dönemi yaklaşıyor", "Bu günlerde genelde \(names) oluyor. Kendine iyi bak.", "pms")
                    }
                }
                return out
            }()
            let deadlineAll: [UNNotificationRequest] = DeadlineStore.read().filter { $0.finished == nil }.flatMap { deadline in
                deadline.alertDates(now: now).map { at, text in
                    let content = UNMutableNotificationContent()
                    content.title = "⏳ " + deadline.title
                    content.body = text + " · " + deadline.due.formatted(.dateTime.day().month(.wide).hour().minute())
                    content.sound = .default
                    content.userInfo = ["deadline": deadline.id.uuidString]
                    var when = TurkeyCalendar.cal.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                    when.timeZone = TurkeyCalendar.cal.timeZone
                    let key = ["deadline", deadline.id.uuidString, String(Int(at.timeIntervalSince1970)), deadline.title, text].joined(separator: "|")
                    return UNNotificationRequest(identifier: key, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
                }
            }
            let parkRequest: UNNotificationRequest? = ParkStore.read().flatMap { spot in
                guard let at = spot.remindAt, at > now else { return nil }
                let content = UNMutableNotificationContent()
                content.title = "🚗 Park süren doluyor"
                content.body = spot.note.isEmpty ? "Arabanın yanına dönme zamanı." : spot.note
                content.sound = .default
                var when = TurkeyCalendar.cal.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                when.timeZone = TurkeyCalendar.cal.timeZone
                // The time is part of the id, so changing the reminder time replaces the old one.
                return UNNotificationRequest(identifier: "park|\(Int(at.timeIntervalSince1970))", content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
            }
            // iOS keeps at most 64 pending notifications and silently drops the rest, so the
            // extras (places, lists, deadlines, cycle, parking) get a fixed share of the budget first.
            let deadlineSoonest = deadlineAll.sorted {
                (($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture) <
                (($1.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture)
            }
            // At the start of each day a quiet notification lists that day's untimed routines, so
            // they sit in Notification Center even before the app is opened (iOS lets only an open
            // app pin its cards; opening the app turns each one into its own pinned card).
            let routineRequests: [UNNotificationRequest] = {
                let cal = TurkeyCalendar.cal
                var out: [UNNotificationRequest] = []
                for offset in 0...1 {
                    let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now))!
                    let at = day.addingTimeInterval(Double((preferences.dayStart ?? 0) * 60))
                    guard at > now else { continue }
                    let titles = items.filter {
                        $0.allDay == true && $0.pinned == true && !$0.done && $0.repeats != nil
                            && cal.startOfDay(for: $0.start) <= day && ($0.end ?? .distantFuture) > at
                    }.map(\.title).sorted()
                    guard !titles.isEmpty else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = "☀️ Günün rutinleri"
                    content.body = titles.joined(separator: " · ")
                    content.interruptionLevel = .passive
                    content.threadIdentifier = "routines"
                    var when = cal.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                    when.timeZone = cal.timeZone
                    out.append(UNNotificationRequest(identifier: "routines|\(Int(at.timeIntervalSince1970))|" + titles.joined(separator: "|"),
                                                     content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
                }
                return out
            }()
            // Exit check: on leaving the chosen place, and/or at a set time on chosen days.
            let exitRequests: [UNNotificationRequest] = {
                let check = ExitStore.read()
                guard check.enabled, !check.items.isEmpty else { return [] }
                let summary = check.items.map { $0 == ExitCheck.phone ? "Telefon (bunu okuyorsan tamamdır 😌)" : $0 }.joined(separator: " · ")
                let tag = stableHash(check.items.joined(separator: ",") + "\(check.radius)")
                func content() -> UNMutableNotificationContent {
                    let c = UNMutableNotificationContent()
                    c.title = "🔑 Ceplerini yokla"
                    c.body = summary
                    c.sound = .default
                    c.userInfo = ["exit": true]
                    return c
                }
                var out: [UNNotificationRequest] = []
                if let place = check.place {
                    let id = "exit|place|\(place.latitude)|\(place.longitude)|\(tag)"
                    let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
                                                  radius: max(100, check.radius), identifier: id)
                    region.notifyOnEntry = false
                    region.notifyOnExit = true
                    out.append(UNNotificationRequest(identifier: id, content: content(), trigger: UNLocationNotificationTrigger(region: region, repeats: true)))
                }
                if check.timeOn {
                    for day in check.days {
                        var when = DateComponents(hour: check.hour, minute: check.minute, weekday: day)
                        when.calendar = TurkeyCalendar.cal
                        when.timeZone = TurkeyCalendar.cal.timeZone
                        out.append(UNNotificationRequest(identifier: "exit|time|\(day)|\(check.hour)|\(check.minute)|\(tag)", content: content(),
                                                         trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true)))
                    }
                }
                return out
            }()
            // Everything lives only on this phone: a quiet weekly nudge to save a backup.
            let backupRequests: [UNNotificationRequest] = {
                guard preferences.backupReminder != false else { return [] }
                let content = UNMutableNotificationContent()
                content.title = "💾 Haftalık yedek"
                content.body = "Kayıtların sadece bu telefonda. Ayarlar’dan bir yedek alıp Dosyalar’da sakla."
                content.interruptionLevel = .passive
                content.userInfo = ["backup": true]
                var when = DateComponents(hour: 20, minute: 0, weekday: 1)
                when.calendar = TurkeyCalendar.cal
                when.timeZone = TurkeyCalendar.cal.timeZone
                return [UNNotificationRequest(identifier: "backup|weekly", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true))]
            }()
            // Study plan: a morning note for the next three days that have a topic.
            let studyRequests: [UNNotificationRequest] = {
                let plan = StudyStore.read()
                let cal = TurkeyCalendar.cal
                var out: [UNNotificationRequest] = []
                for offset in 0...2 {
                    let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now))!
                    guard let at = cal.date(bySettingHour: 8, minute: 30, second: 0, of: day), at > now else { continue }
                    // "Farma · 50 sayfa" when the topic has a page target.
                    let topics = plan.blocks(on: day).map { b in b.topic + (b.target(on: day, today: now).map { " · \($0) sayfa" } ?? "") }
                    guard !topics.isEmpty else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = "📚 Bugün: " + topics.joined(separator: " · ")
                    if let days = plan.daysToExam(now: day), days > 0 {
                        content.body = "\(plan.examTitle ?? "Sınav"): \(days) gün kaldı."
                    } else {
                        content.body = "Çalışma programına bakmak için dokun."
                    }
                    content.interruptionLevel = .passive
                    content.userInfo = ["study": true]
                    var when = cal.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                    when.timeZone = cal.timeZone
                    out.append(UNNotificationRequest(identifier: "study|\(Int(at.timeIntervalSince1970))|" + stableHash(topics.joined()),
                                                     content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
                }
                return out
            }()
            // iOS keeps only 64 pending notifications. Extras are capped so that, even all together
            // (places 8, lists 4, deadlines 6, exit 8, cycle 3, study 3, routines 2, backup, parking), tasks keep 16+.
            let places = Array(placesAll.prefix(8))
            let noteNotices = Array(noteNoticesAll.prefix(4))
            let deadlineRequests = Array(deadlineSoonest.prefix(6))
            let extrasCount = places.count + noteNotices.count + deadlineRequests.count + cycleRequests.count + routineRequests.count + exitRequests.count + backupRequests.count + studyRequests.count + (parkRequest == nil ? 0 : 1)
            let budget = max(16, 64 - extrasCount)
            let taskPlan = make(items, now: now, capacity: budget)
            var seen: Set<UUID> = []
            let firsts = taskPlan.events.filter { seen.insert($0.item.id).inserted }
            // Reserve the nearest first alerts across both calendars. Leave room
            // for near-term repeats before queuing more distant national days.
            let dayLimit = taskPlan.events.count > firsts.count ? min(24, budget / 2) : budget
            let firstDates = firsts.map { (date: $0.date, day: false) } + upcoming.prefix(dayLimit).map { (date: $0.fire, day: true) }
            let slots = firstDates.sorted { $0.date == $1.date ? (!$0.day && $1.day) : $0.date < $1.date }.prefix(budget).filter { $0.day }.count
            let dayNotices = Array(upcoming.prefix(slots))
            let plan = make(items, now: now, capacity: budget - slots)
            let active = Set(items.filter { !$0.done && ($0.end ?? .distantFuture) > now }.map { $0.id.uuidString })
            let delivered = await center.deliveredNotifications()
            center.removeDeliveredNotifications(withIdentifiers: delivered.compactMap {
                guard let id = $0.request.content.userInfo["task"] as? String, !active.contains(id) else { return nil }
                return $0.request.identifier
            })
            // When today's untimed routines are all done, the morning list has nothing left to say.
            let routinesLeft = items.contains {
                $0.allDay == true && $0.pinned == true && !$0.done && $0.repeats != nil
                    && TurkeyCalendar.cal.startOfDay(for: $0.start) <= TurkeyCalendar.cal.startOfDay(for: now)
            }
            if !routinesLeft {
                center.removeDeliveredNotifications(withIdentifiers: delivered.map(\.request.identifier).filter { $0.hasPrefix("routines|") })
            }
            let permission = await center.notificationSettings().authorizationStatus
            let allowed = [.authorized, .provisional, .ephemeral].contains(permission)
            let pending = await center.pendingNotificationRequests()
            var wanted: [String] = []
            if allowed {
                wanted.append(contentsOf: plan.events.map(\.key))
                wanted.append(contentsOf: dayNotices.map(\.key))
                wanted.append(contentsOf: places.map(\.key))
                wanted.append(contentsOf: noteNotices.map(\.key))
                if let parkRequest { wanted.append(parkRequest.identifier) }
                wanted.append(contentsOf: deadlineRequests.map(\.identifier))
                wanted.append(contentsOf: (cycleRequests + routineRequests + exitRequests + backupRequests + studyRequests).map(\.identifier))
            }
            let desired = Set(wanted)
            // Wake-up alarms and YGWB timers manage their own notifications; leave them alone.
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter {
                !desired.contains($0) && !$0.hasPrefix("wake|") && !$0.hasPrefix("ygwb|")
            })
            let installed = Set(pending.map(\.identifier))
            var failed: [String] = []
            if allowed {
                for notice in dayNotices where !installed.contains(notice.key) {
                    do { try await center.add(notice.request()) } catch { failed.append(contentsOf: notice.titles) }
                }
                if let parkRequest, !installed.contains(parkRequest.identifier) { try? await center.add(parkRequest) }
                for request in deadlineRequests where !installed.contains(request.identifier) { try? await center.add(request) }
                for request in cycleRequests + routineRequests + exitRequests + backupRequests + studyRequests where !installed.contains(request.identifier) { try? await center.add(request) }
                for notice in noteNotices where !installed.contains(notice.key) {
                    do { try await center.add(notice.request()) } catch { failed.append(notice.note.title) }
                }
                for notice in places where !installed.contains(notice.key) {
                    do { try await center.add(notice.request()) } catch { failed.append(notice.item.title) }
                }
                for event in plan.events where !installed.contains(event.key) {
                    do { try await center.add(event.request()) } catch { failed.append(event.item.title) }
                }
            }
            guard try Archive.read() == items, try CalendarPreferences.read() == preferences else { continue }
            if !allowed && (!plan.events.isEmpty || !upcoming.isEmpty) { return "Hatırlatmaları almak için bildirim iznini aç." }
            var notes: [String] = []
            let missing = Array(Set(plan.missedFirst + failed)).sorted()
            if !missing.isEmpty { notes.append("Uyarısı sıraya alınamayan görevler: " + missing.joined(separator: ", ")) }
            if !plan.limitedRepeats.isEmpty { notes.append("İlerideki tekrarları yenilemek için uygulamayı yeniden aç: " + plan.limitedRepeats.joined(separator: ", ")) }
            if dayNotices.isEmpty && !upcoming.isEmpty { notes.append("Takvim uyarıları için bildirim sırası dolu. Uygulamayı yeniden açarak sırayı yenile.") }
            return notes.isEmpty ? nil : notes.joined(separator: "\n")
        }
    }
}

extension Array where Element == DayNotice {
    func merged(with other: [DayNotice]) -> [DayNotice] { (self + other).sorted { $0.fire < $1.fire } }
}
