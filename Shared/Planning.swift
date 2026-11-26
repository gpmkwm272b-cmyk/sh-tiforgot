import Foundation

enum Horizon: String, Codable, CaseIterable {
    case near, later
    var title: String { self == .near ? "Bugün" : "Bir ara" }
}

struct Reminder: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var horizon = Horizon.near
    var start = Date()
    var end: Date?
    var important = false
    var minutes = 60
    var done = false
    var meeting: Bool?
    var link: URL?
    var photoID: UUID?
    var repeats: Recurrence?
    var place: Place?
    var onLeave: Bool?
    var pinned: Bool?
    var repeatDays: Int?
    /// Routine extras: what it is, its times (minutes after midnight), steps, and when it was done.
    var kind: RoutineKind?
    var times: [Int]?
    var steps: String?
    var doneLog: [Date]?

    /// Days in the last week on which this routine was done at least once.
    func doneDays(lastDays: Int = 7, now: Date = .now) -> Int {
        let cal = TurkeyCalendar.cal
        let from = cal.date(byAdding: .day, value: -(lastDays - 1), to: cal.startOfDay(for: now))!
        return Set((doneLog ?? []).filter { $0 >= from }.map { cal.startOfDay(for: $0) }).count
    }

    var repeatTitle: String? {
        guard let rule = repeats else { return nil }
        return rule == .everyDays ? "\(repeatDays ?? 2) günde bir" : rule.title
    }

    // Optional fields keep archives from earlier versions readable.
    var meetingAt: Date?
    var alertAt: Date?
    var snoozedUntil: Date?
    var undoUntil: Date?

    var eventTime: Date { meetingAt ?? start }
    var alertTime: Date { max(alertAt ?? start, snoozedUntil ?? .distantPast) }

    func canUndo(at date: Date) -> Bool {
        done && (undoUntil ?? .distantPast) > date && (end ?? .distantFuture) > date
    }

    func active(at date: Date) -> Bool {
        !done && start <= date && (end.map { date < $0 } ?? true)
    }
}

struct Invitation {
    var dates: [Date] = []
    var links: [URL] = []
    var day: Date?
    var dayChoices: [Date] = []

    init(_ text: String) {
        let full = NSRange(text.startIndex..., in: text)
        let source = NSMutableString(string: text)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, range: full).reversed() {
                if let url = match.url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""), !links.contains(url) {
                    links.insert(url, at: 0)
                }
                source.replaceCharacters(in: match.range, with: " ")
            }
        }
        let words = (source as String).lowercased(with: Locale(identifier: "tr_TR"))
        let range = NSRange(words.startIndex..., in: words)
        let ns = words as NSString
        let calendar = TurkeyCalendar.cal
        let now = Date()
        var anchors: [(NSRange, Date)] = []
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        let detected = detector?.matches(in: words, range: range) ?? []
        // ICU reads "[:" as the start of a property class, so keep ":" out of first place in sets.
        let dayPattern = #"\b(bugün|yarın|\d{1,2}[./\-]\d{1,2}[./\-]\d{4})\b"#
        let clockPattern = #"(?<![\d./:])([01]?\d|2[0-3])[.:]([0-5]\d)(?![./:]\d|\d)"#
        guard let days = try? NSRegularExpression(pattern: dayPattern),
              let clocks = try? NSRegularExpression(pattern: clockPattern) else { return }
        for match in days.matches(in: words, range: range) {
            let token = ns.substring(with: match.range)
            var date: Date?
            if token == "bugün" || token == "yarın" {
                date = calendar.date(byAdding: .day, value: token == "yarın" ? 1 : 0, to: now)
            } else {
                let n = token.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                if n.count == 3 {
                    let parts = DateComponents(year: n[2], month: n[1], day: n[0])
                    if parts.isValidDate(in: calendar) { date = calendar.date(from: parts) }
                }
            }
            if let date { anchors.append((match.range, date)) }
        }
        for match in detected where match.date != nil {
            let fragment = ns.substring(with: match.range)
            // A clock on its own must inherit the day from the invitation.
            let remainder = clocks.stringByReplacingMatches(in: fragment, range: NSRange(fragment.startIndex..., in: fragment), withTemplate: "")
            if remainder.range(of: #"\d|pazartesi|salı|çarşamba|perşembe|cuma|cumartesi|pazar|today|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|sunday"#, options: .regularExpression) != nil,
               !anchors.contains(where: { NSIntersectionRange($0.0, match.range).length > 0 }),
               let date = match.date {
                anchors.append((match.range, date))
            }
        }
        anchors.sort { $0.0.location < $1.0.location }
        dayChoices = Array(Set(anchors.map { calendar.startOfDay(for: $0.1) })).sorted()
        day = anchors.first?.1 ?? detected.first?.date
        for clock in clocks.matches(in: words, range: range) {
            guard let h = Int(ns.substring(with: clock.range(at: 1))),
                  let m = Int(ns.substring(with: clock.range(at: 2))) else { continue }
            let base = anchors.last(where: { $0.0.location <= clock.range.location })?.1 ?? day ?? now
            var date = calendar.date(bySettingHour: h, minute: m, second: 0, of: base)
            if let explicit = detected.first(where: {
                NSIntersectionRange($0.range, clock.range).length > 0 &&
                ns.substring(with: $0.range).range(of: #"\b(am|pm|utc|gmt)\b"#, options: .regularExpression) != nil
            })?.date { date = explicit }
            if let date, !dates.contains(date) { dates.append(date) }
        }
        if dates.isEmpty {
            for match in detected {
                guard let date = match.date,
                      ns.substring(with: match.range).range(of: #"\b\d{1,2}\s*(am|pm)\b"#, options: .regularExpression) != nil else { continue }
                if !dates.contains(date) { dates.append(date) }
            }
        }
    }
}

struct AlertPlan {
    struct Event {
        let item: Reminder
        var date: Date
        let repeating: Bool
        var key: String {
            let when = repeating ? "repeat" : String(Int(date.timeIntervalSince1970))
            return ["v2", item.id.uuidString, when, String(item.minutes), item.horizon.rawValue,
                    String(Int(item.eventTime.timeIntervalSince1970)), item.link == nil ? "task" : "join", item.title].joined(separator: "|")
        }
        var following: Event? {
            guard !repeating, item.important, item.minutes > 0 else { return nil }
            let next = date.addingTimeInterval(Double(item.minutes * 60))
            guard next < (item.end ?? .distantFuture) else { return nil }
            return Event(item: item, date: next, repeating: false)
        }
    }

    var events: [Event] = []
    var missedFirst: [String] = []
    var limitedRepeats: [String] = []

    static func make(_ items: [Reminder], now: Date, capacity: Int = 64) -> AlertPlan {
        var result = AlertPlan()
        var first: [Event] = []
        for item in items where !item.done && item.place == nil && (item.end ?? .distantFuture) > now {
            let anchor = item.alertTime
            var next = anchor
            var repeating = false
            if next <= now {
                guard item.important && item.minutes > 0 else { continue }
                let interval = Double(item.minutes * 60)
                repeating = item.end == nil
                next = repeating ? now.addingTimeInterval(interval) :
                    anchor.addingTimeInterval((floor(now.timeIntervalSince(anchor) / interval) + 1) * interval)
            }
            if next < (item.end ?? .distantFuture) {
                first.append(Event(item: item, date: next, repeating: repeating))
            }
        }
        func ordered(_ a: Event, _ b: Event) -> Bool {
            a.date == b.date ? a.item.id.uuidString < b.item.id.uuidString : a.date < b.date
        }
        first.sort(by: ordered)
        result.events = Array(first.prefix(capacity))
        result.missedFirst = first.dropFirst(capacity).map { $0.item.title }
        var repeats = result.events.compactMap(\.following)
        while result.events.count < capacity && !repeats.isEmpty {
            repeats.sort(by: ordered)
            let event = repeats.removeFirst()
            result.events.append(event)
            if let next = event.following { repeats.append(next) }
        }
        result.limitedRepeats = Array(Set(repeats.map { $0.item.title })).sorted()
        return result
    }

}

enum Recurrence: String, Codable, CaseIterable {
    case daily, everyDays, weekdays, weekly, monthly, yearly
    var title: String {
        switch self {
        case .daily: "Her gün"
        case .weekdays: "Hafta içi her gün"
        case .weekly: "Her hafta"
        case .monthly: "Her ay"
        case .yearly: "Her yıl"
        case .everyDays: "Birkaç günde bir"
        }
    }
    func next(after date: Date, days: Int = 2) -> Date {
        let cal = TurkeyCalendar.cal
        switch self {
        case .daily: return cal.date(byAdding: .day, value: 1, to: date)!
        case .everyDays: return cal.date(byAdding: .day, value: max(1, days), to: date)!
        case .weekly: return cal.date(byAdding: .weekOfYear, value: 1, to: date)!
        case .monthly: return cal.date(byAdding: .month, value: 1, to: date)!
        case .yearly: return cal.date(byAdding: .year, value: 1, to: date)!
        case .weekdays:
            var day = cal.date(byAdding: .day, value: 1, to: date)!
            while cal.isDateInWeekend(day) { day = cal.date(byAdding: .day, value: 1, to: day)! }
            return day
        }
    }
}

extension Reminder {
    /// Moves a repeating task to its next occurrence after `now`, keeping its offsets.
    func advanced(after now: Date) -> Reminder? {
        guard let rule = repeats else { return nil }
        var event = eventTime
        if let slots = times?.sorted(), !slots.isEmpty, meeting != true {
            // Several times a day: take the next slot, moving to the next repeat day when the day runs out.
            let cal = TurkeyCalendar.cal
            var day = cal.startOfDay(for: eventTime)
            var found: Date?
            for _ in 0..<800 {
                for minutes in slots {
                    let slot = day.addingTimeInterval(Double(minutes * 60))
                    if slot > eventTime && slot > now { found = slot; break }
                }
                if found != nil { break }
                day = cal.startOfDay(for: rule.next(after: day, days: repeatDays ?? 2))
            }
            guard let found else { return nil }
            event = found
        } else {
            repeat { event = rule.next(after: event, days: repeatDays ?? 2) } while event <= now
        }
        let delta = event.timeIntervalSince(eventTime)
        var copy = self
        copy.start = start.addingTimeInterval(delta)
        copy.meetingAt = meetingAt?.addingTimeInterval(delta)
        copy.alertAt = alertAt?.addingTimeInterval(delta)
        copy.end = end?.addingTimeInterval(delta)
        copy.snoozedUntil = nil
        copy.done = false
        copy.undoUntil = nil
        return copy
    }
}

/// Reads a time out of free text: "yarın 15.00 dişçi", "30 dk sonra çamaşır", "cuma 9:30 toplantı".
struct QuickParse {
    var title: String
    var date: Date?

    init(_ text: String, now: Date = .now) {
        let cal = TurkeyCalendar.cal
        let lower = text.lowercased(with: Locale(identifier: "tr_TR"))
        let source = (lower as NSString).length == (text as NSString).length ? lower : text.lowercased()
        let ns = source as NSString
        var cut: [NSRange] = []
        func find(_ pattern: String) -> NSTextCheckingResult? {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
            return re.firstMatch(in: source, range: NSRange(location: 0, length: ns.length))
        }
        func int(_ m: NSTextCheckingResult, _ i: Int) -> Int? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : Int(ns.substring(with: r))
        }
        let suffix = #"(?:'?(?:de|da|te|ta|e|a))?"#
        var result: Date?

        if let m = find(#"\b(\d{1,3})\s*(dk|dakika|sa|saat)\s*sonra\b"#), let n = int(m, 1) {
            let unit = ns.substring(with: m.range(at: 2))
            result = now.addingTimeInterval(Double(n) * (unit.hasPrefix("d") ? 60 : 3600))
            cut.append(m.range)
        } else {
            var day: Date?
            let weekdays = ["pazar", "pazartesi", "salı", "çarşamba", "perşembe", "cuma", "cumartesi"]
            let months = ["ocak", "şubat", "mart", "nisan", "mayıs", "haziran", "temmuz", "ağustos", "eylül", "ekim", "kasım", "aralık"]
            if let m = find(#"\b(bugün|yarın|öbür gün)\b"# + suffix) {
                let word = ns.substring(with: m.range(at: 1))
                day = cal.date(byAdding: .day, value: word == "bugün" ? 0 : (word == "yarın" ? 1 : 2), to: cal.startOfDay(for: now))
                cut.append(m.range)
            } else if let m = find(#"\b(\d{1,2})[./](\d{1,2})(?:[./](\d{4}))?\b"#), let d = int(m, 1), let mo = int(m, 2), (1...12).contains(mo) {
                var parts = DateComponents(year: int(m, 3) ?? cal.component(.year, from: now), month: mo, day: d)
                if let found = cal.date(from: parts), int(m, 3) == nil, found < cal.startOfDay(for: now) { parts.year! += 1 }
                day = cal.date(from: parts)
                cut.append(m.range)
            } else if let m = find(#"\b(\d{1,2})\s+("# + months.joined(separator: "|") + #")\b"#), let d = int(m, 1) {
                let mo = months.firstIndex(of: ns.substring(with: m.range(at: 2)))! + 1
                var parts = DateComponents(year: cal.component(.year, from: now), month: mo, day: d)
                if let found = cal.date(from: parts), found < cal.startOfDay(for: now) { parts.year! += 1 }
                day = cal.date(from: parts)
                cut.append(m.range)
            } else if let m = find(#"\b("# + weekdays.sorted { $0.count > $1.count }.joined(separator: "|") + #")\b"# + suffix) {
                let wanted = weekdays.firstIndex(of: ns.substring(with: m.range(at: 1)))! + 1
                let today = cal.component(.weekday, from: now)
                day = cal.date(byAdding: .day, value: (wanted - today + 7) % 7, to: cal.startOfDay(for: now))
                cut.append(m.range)
            }
            var clock: (Int, Int)?
            if let m = find(#"(?:\bsaat\s*)?(?<![\d.])([01]?\d|2[0-3])[.:]([0-5]\d)(?![\d.])"# + suffix), let h = int(m, 1), let mi = int(m, 2) {
                clock = (h, mi); cut.append(m.range)
            } else if let m = find(#"\bsaat\s*([01]?\d|2[0-3])\b"# + suffix), let h = int(m, 1) {
                clock = (h, 0); cut.append(m.range)
            }
            if let clock {
                var base = day ?? cal.startOfDay(for: now)
                var date = cal.date(bySettingHour: clock.0, minute: clock.1, second: 0, of: base)!
                if day == nil && date <= now { base = cal.date(byAdding: .day, value: 1, to: base)!; date = cal.date(bySettingHour: clock.0, minute: clock.1, second: 0, of: base)! }
                result = date
            } else if let day {
                result = cal.date(bySettingHour: 9, minute: 0, second: 0, of: day)
            }
        }
        let cleaned = NSMutableString(string: text)
        for range in cut.sorted(by: { $0.location > $1.location }) { cleaned.replaceCharacters(in: range, with: " ") }
        title = (cleaned as String).components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
        date = result
    }
}

/// A saved spot for arrive/leave reminders.
struct Place: Codable, Equatable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var radius: Double = 150
}

/// A list of free-form notes, such as a shopping list.
struct NoteList: Codable, Equatable, Identifiable {
    var id = UUID()
    var title = ""
    var body = ""
    var updated = Date()
    var remindAt: Date?
    var place: Place?
    var onLeave: Bool?
}

/// Where the car was left.
struct ParkSpot: Codable, Equatable {
    var latitude: Double?
    var longitude: Double?
    var note = ""
    var hasPhoto = false
    var saved = Date()
    var remindAt: Date?
}

enum RoutineKind: String, Codable, CaseIterable {
    case medicine, skin, sport, other
    var emoji: String {
        switch self { case .medicine: "💊"; case .skin: "🧴"; case .sport: "💪"; case .other: "📌" }
    }
    var title: String {
        switch self { case .medicine: "İlaç"; case .skin: "Cilt bakımı"; case .sport: "Spor"; case .other: "Diğer" }
    }
}

/// A project or submission with a due date and optional milestones.
struct Deadline: Codable, Equatable, Identifiable {
    struct Step: Codable, Equatable, Identifiable {
        var id = UUID()
        var title = ""
        var due: Date?
        var done = false
    }
    var id = UUID()
    var title = ""
    var due = Date()
    var steps: [Step] = []
    var note = ""
    var finished: Date?

    func daysLeft(now: Date = .now) -> Int {
        let cal = TurkeyCalendar.cal
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: due)).day ?? 0
    }
    var progress: Double {
        steps.isEmpty ? 0 : Double(steps.filter(\.done).count) / Double(steps.count)
    }
    /// 09.00 heads-ups a week, three days and a day before, and on the morning itself.
    func alertDates(now: Date = .now) -> [(Date, String)] {
        let cal = TurkeyCalendar.cal
        let day = cal.startOfDay(for: due)
        var result: [(Date, String)] = []
        for (lead, text) in [(7, "1 hafta kaldı"), (3, "3 gün kaldı"), (1, "Yarın son gün"), (0, "Bugün son gün")] {
            let at = cal.date(bySettingHour: 9, minute: 0, second: 0, of: cal.date(byAdding: .day, value: -lead, to: day)!)!
            if at > now && at < due { result.append((at, text)) }
        }
        for step in steps where !step.done {
            guard let stepDue = step.due else { continue }
            let at = cal.date(bySettingHour: 9, minute: 0, second: 0, of: cal.startOfDay(for: stepDue))!
            if at > now { result.append((at, "Adım: " + step.title)) }
        }
        return result
    }
}
